@tool
extends RefCounted

# Each editor operation owns a runner. Only the worker touches process
# handles; the main thread reads copies of progress under this mutex.
var _mutex := Mutex.new()
var _live: Dictionary = {"phase": "", "percent": -1, "speed": "", "lines": [], "can_cancel": false, "cancel_requested": false}
var _cancel := false
var _history_count := 12
const IGNORE_RULES = ["/.godot/", "/.import/", "/.mono/", "/export_presets.cfg.local", "/mono_crash.*", ".DS_Store", "Thumbs.db"]

func progress_snapshot() -> Dictionary:
	_mutex.lock()
	var copy := _live.duplicate(true)
	_live["lines"] = []
	_mutex.unlock()
	return copy

func request_cancel() -> void:
	_mutex.lock()
	if _live["can_cancel"]:
		_cancel = true
		_live["cancel_requested"] = true
	_mutex.unlock()

func _is_cancelled() -> bool:
	_mutex.lock()
	var value := _cancel
	_mutex.unlock()
	return value

func _set_phase(phase: String, cancellable: bool = false) -> void:
	_mutex.lock()
	_live["phase"] = phase
	_live["percent"] = -1
	_live["speed"] = ""
	_live["can_cancel"] = cancellable and not _cancel
	_mutex.unlock()

func _publish_line(line: String, regex: RegEx, speed_regex: RegEx) -> void:
	var clean := line.strip_edges()
	if clean.is_empty():
		return
	var matched := regex.search(clean)
	var speed_match := speed_regex.search(clean)
	_mutex.lock()
	if matched != null:
		var phase: String = matched.get_string(1).strip_edges()
		if phase != _live["phase"]:
			_live["speed"] = ""
		_live["phase"] = phase
		_live["percent"] = clampi(int(matched.get_string(2)), 0, 100)
		if speed_match != null:
			_live["speed"] = speed_match.get_string(1)
	else:
		var lines: Array = _live["lines"]
		lines.append(clean.left(4096))
		if lines.size() > 200:
			lines.pop_front()
	_mutex.unlock()

# Preserve bytes across reads (including multibyte UTF-8) and recognize
# both CR progress updates and newline-terminated command output.
func _consume(bytes: PackedByteArray, pending: PackedByteArray, regex: RegEx, speed_regex: RegEx) -> PackedByteArray:
	pending.append_array(bytes)
	var start := 0
	for i in range(pending.size()):
		if pending[i] == 10 or pending[i] == 13:
			if i > start:
				_publish_line(pending.slice(start, i).get_string_from_utf8(), regex, speed_regex)
			start = i + 1
	if start > 0:
		pending = pending.slice(start)
	if pending.size() > 65536:
		_publish_line(pending.get_string_from_utf8(), regex, speed_regex)
		pending.clear()
	return pending

func _arguments(root: String, args: Array) -> PackedStringArray:
	var argv := PackedStringArray(["-C", root, "-c", "protocol.ext.allow=never", "-c", "protocol.file.allow=never", "-c", "core.quotepath=false", "-c", "color.ui=false"])
	for arg in args:
		argv.append(str(arg))
	return argv

func run(root: String, args: Array) -> Dictionary:
	var command: String = str(args[0])
	# Only network commands use the new transport. Keep exact exit-code
	# and output behavior for all existing plumbing and local mutations.
	if command in ["fetch", "push", "pull"]:
		var version := Engine.get_version_info()
		if int(version["major"]) > 4 or int(version["minor"]) >= 6:
			return _stream(root, args)
	_set_phase("Git " + command)
	var output: Array = []
	var code := OS.execute("git", _arguments(root, args), output, true, false)
	return {"code": code, "text": "".join(PackedStringArray(output)).strip_edges()}

func _stream(root: String, args: Array) -> Dictionary:
	var command: String = str(args[0])
	var network_args := args.duplicate()
	network_args.insert(1, "--progress")
	# Windows supports terminating the launched process tree. On other
	# platforms and during pull (which may merge/rebase), do not kill Git.
	var cancellable := OS.get_name() == "Windows" and command in ["fetch", "push"]
	_set_phase("Git " + command, false)
	var child := OS.execute_with_pipe("git", _arguments(root, network_args), false)
	if child.is_empty():
		return failure("Could not launch Git with redirected pipes.")
	var pid: int = child["pid"]
	var stdout: FileAccess = child["stdio"]
	var stderr: FileAccess = child["stderr"]
	var percent_regex := RegEx.new()
	percent_regex.compile("(?i)^(?:remote:\\s*)?([^:]+):\\s*(\\d{1,3})%")
	var speed_regex := RegEx.new()
	speed_regex.compile("([0-9.,]+\\s*(?:[KMGT]i?B|B)/s)")
	var out_pending := PackedByteArray()
	var err_pending := PackedByteArray()
	var out_tail := PackedByteArray()
	var err_tail := PackedByteArray()
	var killed := false
	var kill_failed := false
	var quiet_reads := 0
	var exit_seen := false
	_set_phase("Git " + command, cancellable)
	while true:
		# Read both pipes even after the process exits, so final messages
		# are not lost. Non-blocking reads never wait for a newline.
		var out_bytes := stdout.get_buffer(8192)
		var err_bytes := stderr.get_buffer(8192)
		if not out_bytes.is_empty():
			out_pending = _consume(out_bytes, out_pending, percent_regex, speed_regex)
			out_tail.append_array(out_bytes)
			if out_tail.size() > 131072:
				out_tail = out_tail.slice(out_tail.size() - 131072)
		if not err_bytes.is_empty():
			err_pending = _consume(err_bytes, err_pending, percent_regex, speed_regex)
			err_tail.append_array(err_bytes)
			if err_tail.size() > 131072:
				err_tail = err_tail.slice(err_tail.size() - 131072)
		var running := OS.is_process_running(pid)
		if running and cancellable and _is_cancelled() and not killed and not kill_failed:
			# Target only the process tree launched by this operation.
			# Git may have already updated the remote; never claim rollback.
			var ignored: Array = []
			var kill_code := OS.execute("taskkill.exe", PackedStringArray(["/PID", str(pid), "/T", "/F"]), ignored, true, false)
			killed = kill_code == 0
			kill_failed = not killed
			_set_phase("Cancelling Git" if killed else "Cancellation unavailable; waiting for Git")
		if not running:
			if not exit_seen:
				exit_seen = true
				_mutex.lock()
				_live["can_cancel"] = false
				_mutex.unlock()
			if out_bytes.is_empty() and err_bytes.is_empty():
				quiet_reads += 1
			else:
				quiet_reads = 0
			if quiet_reads >= 5:
				break
		OS.delay_msec(15)
	if not out_pending.is_empty():
		_publish_line(out_pending.get_string_from_utf8(), percent_regex, speed_regex)
	if not err_pending.is_empty():
		_publish_line(err_pending.get_string_from_utf8(), percent_regex, speed_regex)
	var code := OS.get_process_exit_code(pid)
	stdout.close()
	stderr.close()
	_mutex.lock()
	_live["can_cancel"] = false
	_mutex.unlock()
	var output := (out_tail.get_string_from_utf8() + "\n" + err_tail.get_string_from_utf8()).strip_edges()
	if killed:
		return {"code": 130, "text": "Transfer interrupted. Git may have already changed local or remote refs; verify status before retrying.\n" + output}
	if kill_failed or _is_cancelled():
		output = "Cancellation could not be confirmed; Git was allowed to finish. Verify repository status.\n" + output
	return {"code": code, "text": output}

static func success(result: Dictionary) -> bool:
	return int(result["code"]) == 0

static func normalized(path: String) -> String:
	var value := path.replace("\\", "/").simplify_path().trim_suffix("/")
	return value.to_lower() if OS.get_name() == "Windows" else value

func snapshot(root: String) -> Dictionary:
	var version := run(root, ["--version"])
	if not success(version):
		return {"available": false, "repo": false, "message": "Git not found. Install Git, restart Godot and retry."}
	# Do not act in a repository selected through inherited Git environment overrides.
	for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR"]:
		if not OS.get_environment(key).is_empty():
			return {"available": false, "repo": false, "message": "Unset inherited " + key + " before launching Godot."}
	var top := run(root, ["rev-parse", "--show-toplevel"])
	if not success(top):
		return {"available": true, "repo": false, "message": "No local Git repository detected.", "version": version["text"]}
	if normalized(str(top["text"])) != normalized(root):
		return {"available": false, "repo": false, "message": "Project is inside another repository. Open the repository root."}
	var head := run(root, ["rev-parse", "--verify", "HEAD"])
	var branch := run(root, ["symbolic-ref", "--quiet", "--short", "HEAD"])
	var upstream := run(root, ["rev-parse", "--abbrev-ref", "@{u}"])
	var origin := run(root, ["remote", "get-url", "origin"])
	var push_urls := run(root, ["remote", "get-url", "--push", "--all", "origin"])
	var status := run(root, ["status", "--porcelain=v1", "-b"])
	var history := run(root, ["log", "--oneline", "-n", str(_history_count)])
	var branch_refs := run(root, ["for-each-ref", "--format=%(refname) %(upstream)", "refs/heads/"])
	var branches := PackedStringArray()
	var tracked_refs: Dictionary = {}
	if success(branch_refs):
		for line in str(branch_refs["text"]).split("\n", false):
			var fields := line.strip_edges().split(" ", false)
			if fields.is_empty() or not fields[0].begins_with("refs/heads/"):
				continue
			branches.append(fields[0].trim_prefix("refs/heads/"))
			if fields.size() > 1:
				tracked_refs[fields[1]] = true
	var remote_branches := PackedStringArray()
	var remote_refs := run(root, ["for-each-ref", "--format=%(refname) %(symref)", "refs/remotes/"])
	if success(remote_refs):
		for line in str(remote_refs["text"]).split("\n", false):
			var fields := line.strip_edges().split(" ", false)
			# Ignore symbolic refs (including origin/HEAD) and existing upstreams.
			if fields.size() == 1 and fields[0].begins_with("refs/remotes/") and not tracked_refs.has(fields[0]):
				remote_branches.append(fields[0])
	var stashes := run(root, ["stash", "list", "--format=%gd%x09%H%x09%gs"])
	var tracked_origin := {"code": 1, "text": ""}
	if success(branch) and success(origin):
		tracked_origin = run(root, ["rev-parse", "--verify", "refs/remotes/origin/" + str(branch["text"]) + "^{commit}"])
	var author := run(root, ["var", "GIT_AUTHOR_IDENT"])
	var committer := run(root, ["var", "GIT_COMMITTER_IDENT"])
	return {"available": true, "repo": true, "head": success(head), "branch": branch["text"] if success(branch) else "HEAD",
		"upstream": upstream["text"] if success(upstream) else "", "origin": origin["text"] if success(origin) else "",
		"head_oid": head["text"] if success(head) else "", "origin_oid": tracked_origin["text"] if success(tracked_origin) else "",
		"push_urls": push_urls["text"] if success(push_urls) else "",
		"status": status["text"] if success(status) else "Status unavailable.", "history": history["text"] if success(history) else "",
		"branches": branches, "remote_branches": remote_branches,
		"stashes": parse_stashes(str(stashes["text"])) if success(stashes) else [],
		"identity": success(author) and success(committer), "message": version["text"]}

static func parse_stashes(output: String) -> Array:
	var entries: Array = []
	for line in output.split("\n", false):
		var fields := line.split("\t", true, 2)
		if fields.size() == 3 and fields[0].begins_with("stash@{"):
			entries.append({"ref": fields[0], "oid": fields[1], "label": fields[0] + ": " + fields[2]})
	return entries

func valid_branch(root: String, name: String) -> bool:
	if name.is_empty() or name.begins_with("-") or name == "HEAD" or name.contains("\n") or name.contains("\r"):
		return false
	return success(run(root, ["check-ref-format", "refs/heads/" + name]))

func check_switch_operation(root: String) -> Dictionary:
	# Never implicitly abandon a merge, rebase or sequencer operation.
	for marker in ["MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply", "sequencer"]:
		var result := run(root, ["rev-parse", "--git-path", marker])
		if not success(result):
			return failure("Cannot verify Git operation state. Switch cancelled.")
		var path: String = str(result["text"])
		if not path.is_absolute_path():
			path = root.path_join(path)
		if FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
			return failure("Finish or abort the in-progress Git operation before using Stash & Switch or Force Switch.")
	return {"code": 0, "text": ""}

func branch_action(root: String, action: String, data: Dictionary, state: Dictionary) -> Dictionary:
	var name: String = str(data.get("branch", ""))
	var remote_only: bool = data.get("remote", false)
	var switching: bool = action in ["branch_switch", "branch_stash_switch", "branch_force_switch"]
	if remote_only:
		if not switching:
			return failure("Only local branches can be created or deleted here.")
		if not name.begins_with("refs/remotes/") or not name in state.get("remote_branches", PackedStringArray()):
			return failure("The selected remote branch is no longer available. Fetch and try again.")
	else:
		if not valid_branch(root, name):
			return failure("Enter a valid local branch name.")
		var exists: bool = name in state.get("branches", PackedStringArray())
		if action == "branch_create":
			if exists:
				return failure("A local branch with that name already exists.")
			return run(root, ["switch", "-c", name])
		if not exists:
			return failure("The selected local branch no longer exists. Refresh Git status.")
		if name == state.get("branch", ""):
			return failure("The selected branch is already checked out.")
	if not switching:
		# Git's ordinary merged-branch check is retained. Never use -D here.
		return run(root, ["branch", "-d", "--", name])
	if state.get("status", "Status unavailable.") == "Status unavailable.":
		return failure("Git status unavailable. Switch cancelled.")
	var args: Array = ["switch"]
	# -f also handles obstructing untracked files on Git versions where
	# --discard-changes alone does not. Never use -C or git clean.
	args.append("-f" if action == "branch_force_switch" else "--no-overwrite-ignore")
	args.append("--track" if remote_only else "--no-guess")
	args.append("--")
	args.append(name)
	if action != "branch_switch":
		var operation := check_switch_operation(root)
		if not success(operation):
			return operation
	if action == "branch_force_switch":
		if not data.get("confirmed", false) or state.get("branch", "") != data.get("source_branch", "") or state.get("head_oid", "") != data.get("source_head", "") or state.get("status", "") != data.get("source_status", ""):
			return failure("Repository state changed or confirmation is missing. Review and confirm again.")
	if action == "branch_stash_switch":
		var label: String = name.trim_prefix("refs/remotes/") if remote_only else name
		var saved := run(root, ["stash", "push", "--include-untracked", "-m", "GitTools: before switching to " + label])
		if not success(saved):
			saved["text"] = str(saved["text"]) + "\nStash failed; no branch switch attempted. Inspect status and the stash list."
			return saved
		var remaining := run(root, ["status", "--porcelain=v1", "--untracked-files=all"])
		if not success(remaining) or not str(remaining["text"]).is_empty():
			return failure(str(saved["text"]) + "\nWorking tree is not clean after stashing. Switch skipped; inspect status and the stash list.")
		var switched := run(root, args)
		switched["text"] = str(saved["text"]) + "\n" + str(switched["text"]) + ("\nAny saved stash remains available in the Stash section." if success(switched) else "\nSwitch failed. Any saved stash is retained; use the Stash section to recover it.")
		return switched
	var result := run(root, args)
	if action == "branch_switch" and not success(result):
		result["text"] = str(result["text"]) + "\nReview the error; Stash & Switch can preserve local changes, or Force Switch can discard them."
	return result

func stash_action(root: String, action: String, data: Dictionary, state: Dictionary) -> Dictionary:
	if action == "stash":
		var args: Array = ["stash", "push"]
		if bool(data.get("untracked", false)):
			args.append("--include-untracked")
		var message: String = str(data.get("message", "")).strip_edges()
		if not message.is_empty():
			args.append("-m")
			args.append(message)
		return run(root, args)
	var selected: String = str(data.get("ref", ""))
	var oid: String = str(data.get("oid", ""))
	for entry in state.get("stashes", []):
		if entry["ref"] == selected and entry["oid"] == oid:
			# Resolve the selected stash again immediately before acting.
			var actual := run(root, ["rev-parse", "--verify", selected])
			if not success(actual) or actual["text"] != oid:
				break
			return run(root, ["stash", "pop" if action == "stash_pop" else "apply", "--", selected])
	return failure("The stash list changed. Refresh and select the intended stash again.")

static func valid_remote(url: String) -> bool:
	if url.is_empty() or url.begins_with("-") or url.contains(" ") or url.contains("\n") or url.contains("\r") or url.contains("?") or url.contains("#"):
		return false
	if url.begins_with("https://"):
		return not url.trim_prefix("https://").get_slice("/", 0).contains("@")
	if url.begins_with("ssh://"):
		return not url.trim_prefix("ssh://").get_slice("/", 0).contains(":") # no embedded password
	return url.begins_with("git@") and url.contains(":") and not url.contains("::")

static func write_ignore(root: String) -> String:
	var path := root.path_join(".gitignore")
	if FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "Could not write .gitignore."
	file.store_string("# Godot generated files\n/.godot/\n/.import/\n/export_presets.cfg.local\n/mono_crash.*\n/.mono/\n.DS_Store\nThumbs.db\n")
	file.close()
	return ""

static func failure(message: String) -> Dictionary:
	return {"code": 1, "text": message}

# Reject paths that checkout cannot safely reconcile. This includes linked
# directories, nested repositories, generated data and case collisions.
static func inspect_path(root: String, relative: String) -> Dictionary:
	if relative.is_empty() or relative.begins_with("/") or relative.contains("\\") or relative.contains(":") or relative.contains("\t") or relative.begins_with("\""):
		return failure("Unsupported remote path: " + relative)
	var parts := relative.split("/")
	var current := root
	for i in range(parts.size()):
		var part: String = parts[i]
		var lower := part.to_lower()
		if part.is_empty() or part == "." or part == ".." or lower == ".git" or lower == ".godot" or lower == ".import" or lower == ".mono":
			return failure("Remote contains a generated or unsafe path: " + relative)
		if part.ends_with(".") or part.ends_with(" ") or part.contains("*") or part.contains("?") or part.contains("<") or part.contains(">") or part.contains("|") or part.contains("\""):
			return failure("Unsupported remote path: " + relative)
		var stem := lower.get_slice(".", 0)
		if stem in ["con", "prn", "aux", "nul", "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9", "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9"]:
			return failure("Unsupported reserved name: " + relative)
		var directory := DirAccess.open(current)
		if directory != null:
			if directory.is_link(part):
				return failure("Linked local path: " + relative)
			for existing in directory.get_files() + directory.get_directories():
				if existing.to_lower() == lower and existing != part:
					return failure("Case-only path collision: " + relative)
		current = current.path_join(part)
		if i < parts.size() - 1:
			if FileAccess.file_exists(current):
				return failure("Local file blocks remote directory: " + relative)
			if DirAccess.dir_exists_absolute(current.path_join(".git")) or FileAccess.file_exists(current.path_join(".git")):
				return failure("Nested local repository blocks import: " + relative)
		elif DirAccess.dir_exists_absolute(current):
			return failure("Local directory blocks remote file: " + relative)
	return {"code": 0, "present": FileAccess.file_exists(current)}

func remote_plan(root: String, revision: String) -> Dictionary:
	var tree := run(root, ["ls-tree", "-r", "--full-tree", revision])
	if not success(tree):
		return tree
	var missing: Array[String] = []
	var conflicts: Array[String] = []
	var spellings: Dictionary = {}
	for line in str(tree["text"]).split("\n", false):
		var tab := line.find("\t")
		if tab < 0:
			return failure("Could not read remote tree safely.")
		var fields := line.left(tab).split(" ", false)
		var relative := line.substr(tab + 1)
		if fields.size() != 3 or fields[0] not in ["100644", "100755"] or fields[1] != "blob":
			return failure("Remote contains an unsupported symlink or submodule: " + relative)
		var prefix := ""
		for part in relative.split("/"):
			prefix = prefix.path_join(part) if not prefix.is_empty() else part
			var key := prefix.to_lower()
			if spellings.has(key) and spellings[key] != prefix:
				return failure("Remote has a case-only path collision: " + prefix)
			spellings[key] = prefix
		var inspected := inspect_path(root, relative)
		if not success(inspected):
			return inspected
		if not inspected["present"]:
			missing.append(relative)
		else:
			var hash := run(root, ["hash-object", "--path=" + relative, "--", relative])
			if not success(hash):
				return hash
			if str(hash["text"]) != fields[2]:
				conflicts.append(relative)
	return {"code": 0, "missing": missing, "conflicts": conflicts}

func clean_index(root: String) -> Dictionary:
	var index := run(root, ["ls-files", "--stage"])
	if not success(index):
		return index
	for line in str(index["text"]).split("\n", false):
		var tab := line.find("\t")
		if tab < 0:
			return failure("Cannot inspect staged paths safely.")
		var relative := line.substr(tab + 1).trim_prefix("\"").to_lower()
		if line.begins_with("160000 ") or relative.begins_with(".godot/") or relative.begins_with(".import/") or relative.begins_with(".mono/"):
			return failure("Index contains nested Git or generated Godot data. Review it with Git before committing.")
	return {"code": 0, "text": ""}

func prepare(root: String, data: Dictionary) -> Dictionary:
	var url: String = data["url"]
	var before := snapshot(root)
	if not before.get("available", false):
		return failure(before["message"])
	if before.get("head", false):
		return failure("Local commits already exist. Use normal push/pull.")
	if not valid_remote(url):
		return failure("Enter an HTTPS or SSH URL without embedded credentials.")
	if before.get("repo", false) and not str(before.get("origin", "")).is_empty() and before["origin"] != url:
		return failure("Origin differs. Existing origin will not be replaced.")
	var result: Dictionary
	if before.get("repo", false):
		result = run(root, ["ls-files", "--stage"])
		if not success(result):
			return result
		if not str(result["text"]).is_empty():
			return failure("Local unborn repository already has staged files. Unstage or review them before connecting.")
	var preferred: String = str(data.get("default_branch", "main")).strip_edges()
	var target := preferred
	var revision := ""
	var plan: Dictionary = {}
	if data.has("revision"):
		target = data["branch"]
		revision = data["revision"]
		var reference := run(root, ["rev-parse", "--verify", "refs/remotes/origin/" + target])
		if not success(reference) or reference["text"] != revision:
			return failure("Remote reference changed. Review setup again.")
		plan = remote_plan(root, revision)
		if not success(plan):
			return plan
		if plan["conflicts"] != data["conflicts"] or plan["missing"] != data["missing"]:
			return failure("Local files changed during review. Start connection again.")
	else:
		var remote := run(root, ["ls-remote", "--symref", url])
		if not success(remote):
			return remote
		var heads: Array[String] = []
		var default_branch := ""
		for line in str(remote["text"]).split("\n", false):
			var fields := line.split("\t")
			if fields.size() != 2:
				continue
			if fields[0].begins_with("ref: refs/heads/") and fields[1] == "HEAD":
				default_branch = fields[0].trim_prefix("ref: refs/heads/")
			elif fields[1].begins_with("refs/heads/"):
				heads.append(fields[1].trim_prefix("refs/heads/"))
		if not str(remote["text"]).is_empty():
			if default_branch in heads:
				target = default_branch
			elif preferred in heads:
				target = preferred
			elif heads.size() == 1:
				target = heads[0]
			else:
				return failure("Remote default branch is ambiguous or has no branch commits. Configure its default branch first.")
		if not success(run(root, ["check-ref-format", "refs/heads/" + target])):
			return failure("Invalid remote branch name.")
		if not before.get("repo", false):
			result = run(root, ["init", "-b", target])
			if not success(result):
				return result
		if str(before.get("origin", "")).is_empty():
			result = run(root, ["remote", "add", "origin", url])
			if not success(result):
				return result
		if not str(data["name"]).is_empty() and not str(data["email"]).is_empty():
			result = run(root, ["config", "--local", "user.name", data["name"]])
			if not success(result):
				return result
			result = run(root, ["config", "--local", "user.email", data["email"]])
			if not success(result):
				return result
		if not snapshot(root).get("identity", false):
			return failure("Enter Git author name and email, then resume setup.")
		if not heads.is_empty():
			var ref := "refs/remotes/origin/" + target
			result = run(root, ["fetch", "--no-tags", "origin", "refs/heads/" + target + ":" + ref])
			if not success(result):
				return result
			result = run(root, ["rev-parse", "--verify", ref])
			if not success(result):
				return result
			revision = result["text"]
			plan = remote_plan(root, revision)
			if not success(plan):
				return plan
			if not plan["conflicts"].is_empty():
				var review := data.duplicate(true)
				review.merge({"branch": target, "revision": revision, "missing": plan["missing"], "conflicts": plan["conflicts"]}, true)
				return {"code": 0, "text": "Remote history fetched. Review overlapping files before import.", "review": review}
	if not revision.is_empty():
		# Attach the fetched tree as the baseline. No checkout of existing files.
		result = run(root, ["read-tree", revision])
		if not success(result):
			return result
		for relative in plan["missing"]:
			# No --force. If a file appeared after preflight, Git refuses overwrite.
			result = run(root, ["checkout-index", "--", relative])
			if not success(result):
				var cleanup := run(root, ["read-tree", "--empty"])
				return failure(str(result["text"]) + "\nImport stopped; imported files may remain. Index reset: " + str(success(cleanup)))
	var ignore_error := write_ignore(root)
	if not ignore_error.is_empty():
		if not revision.is_empty():
			run(root, ["read-tree", "--empty"])
		return failure(ignore_error)
	for generated in [".godot/", ".import/"]:
		# Godot 4 normally only requires .godot; older .import may be absent.
		if generated == ".import/" and not DirAccess.dir_exists_absolute(root.path_join(generated)):
			continue
		if not success(run(root, ["check-ignore", "--no-index", "-q", "--", generated])):
			if not revision.is_empty():
				run(root, ["read-tree", "--empty"])
			return failure("Add /" + generated + " to your existing .gitignore before continuing. Imported files may remain.")
	result = run(root, ["symbolic-ref", "HEAD", "refs/heads/" + target])
	if not success(result):
		if not revision.is_empty():
			run(root, ["read-tree", "--empty"])
		return result
	if not revision.is_empty():
		result = run(root, ["update-ref", "refs/heads/" + target, revision, "0".repeat(revision.length())])
		if not success(result):
			return result
		result = run(root, ["branch", "--set-upstream-to=origin/" + target, target])
		if not success(result):
			return result
	result = run(root, ["add", "-A"])
	if not success(result):
		return result
	result = clean_index(root)
	if not success(result):
		return result
	var staged := run(root, ["diff", "--cached", "--quiet"])
	if revision.is_empty() or staged["code"] == 1:
		result = run(root, ["commit", "-m", "Initial Godot project commit" if revision.is_empty() else "Connect existing Godot project"])
		if not success(result):
			return result
	elif staged["code"] != 0:
		return staged
	var pushed := run(root, ["push", "-u", "origin", target])
	if success(pushed) and not revision.is_empty():
		pushed["text"] = "Preserved remote history; imported %d missing file(s), kept %d differing local file(s).\n%s" % [plan["missing"].size(), plan["conflicts"].size(), pushed["text"]]
	return pushed

# Explicitly bound to the branch, commit and remote shown in confirmation.
func danger_action(root: String, action: String, data: Dictionary, state: Dictionary) -> Dictionary:
	var branch: String = str(state.get("branch", "HEAD"))
	if branch != data.get("branch", "") or state.get("head_oid", "") != data.get("head_oid", ""):
		return failure("Branch or HEAD changed since confirmation. Refresh and review again.")
	if action == "discard_tracked":
		if state.get("status", "") != data.get("status", "") or state.get("status", "") == "Status unavailable.":
			return failure("Working tree status changed or is unavailable. Refresh and confirm again.")
		return run(root, ["restore", "--source=HEAD", "--staged", "--worktree", "--", "."])
	if action == "clean_preview":
		var preview := run(root, ["clean", "-nd"])
		if success(preview) and str(preview["text"]).length() > 12000:
			return failure("Cleanup preview exceeds the review limit. Review and clean smaller sets of files with Git outside the editor.")
		if success(preview) and not str(preview["text"]).is_empty():
			preview["clean_review"] = {"branch": branch, "head_oid": state["head_oid"], "preview": preview["text"]}
		elif success(preview):
			preview["text"] = "No non-ignored untracked files to remove."
		return preview
	if action == "clean_untracked":
		var preview := run(root, ["clean", "-nd"])
		if not success(preview):
			return preview
		if str(preview["text"]).is_empty() or preview["text"] != data.get("preview", ""):
			return failure("Untracked-file preview changed. Review again before deleting.")
		# No -x or second -f: preserve ignored files and nested repositories.
		return run(root, ["clean", "-fd"])
	if branch == "HEAD" or not valid_branch(root, branch):
		return failure("Select a local branch first.")
	if state.get("origin", "") != data.get("origin", "") or not valid_remote(str(state.get("origin", ""))):
		return failure("Origin changed or is unsupported. Refresh and review again.")
	var remote_ref := "refs/heads/" + branch
	var tracking_ref := "refs/remotes/origin/" + branch
	if action == "force_push":
		var expected: String = str(data.get("origin_oid", ""))
		if state.get("push_urls", "") != state.get("origin", "") or state.get("push_urls", "") != data.get("push_urls", ""):
			return failure("Force push requires a single push destination identical to the fetch URL. Review origin configuration externally.")
		if expected.is_empty() or state.get("origin_oid", "") != expected:
			return failure("Remote-tracking commit changed or is missing. Fetch, review, then confirm again.")
		# Exact lease and exact destination; never force every configured ref.
		return run(root, ["push", "--force-with-lease=" + remote_ref + ":" + expected, "origin", str(data["head_oid"]) + ":" + remote_ref])
	if action == "force_pull":
		if state.get("status", "") == "Status unavailable." or state.get("status", "") != data.get("status", ""):
			return failure("Working tree status changed or is unavailable. Refresh and review again.")
		var fetched := run(root, ["fetch", "--no-tags", "origin", "+" + remote_ref + ":" + tracking_ref])
		if not success(fetched):
			return fetched
		# A late cancel request must not proceed to the destructive step.
		_set_phase("Checking before reset")
		if _is_cancelled():
			return {"code": 130, "text": "Force pull stopped after fetch; no hard reset was performed."}
		var after := snapshot(root)
		if after.get("branch", "") != branch or after.get("head_oid", "") != data["head_oid"] or after.get("origin", "") != data["origin"] or after.get("status", "") == "Status unavailable.":
			return failure("Repository changed during fetch. Hard reset skipped.")
		# Compare the worktree lines, excluding the branch's ahead/behind summary.
		var initial_status: String = str(state["status"])
		var latest_status: String = str(after["status"])
		if initial_status.get_slice("\n", 0).begins_with("##"):
			initial_status = initial_status.substr(initial_status.find("\n") + 1) if initial_status.contains("\n") else ""
		if latest_status.get_slice("\n", 0).begins_with("##"):
			latest_status = latest_status.substr(latest_status.find("\n") + 1) if latest_status.contains("\n") else ""
		if initial_status != latest_status:
			return failure("Working tree status changed during fetch. Hard reset skipped.")
		var target := run(root, ["rev-parse", "--verify", tracking_ref + "^{commit}"])
		if not success(target):
			return target
		return run(root, ["reset", "--hard", str(target["text"])])
	return failure("Unknown destructive action.")

func ignore_plan(root: String) -> Dictionary:
	var dir := DirAccess.open(root)
	if dir == null or dir.is_link(".gitignore") or DirAccess.dir_exists_absolute(root.path_join(".gitignore")):
		return failure(".gitignore is a linked or invalid path; it will not be edited.")
	var path := root.path_join(".gitignore")
	var exists := FileAccess.file_exists(path)
	var bytes := PackedByteArray()
	if exists:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null or file.get_length() > 1024 * 1024:
			return failure("Cannot safely read .gitignore (maximum 1 MiB).")
		bytes = file.get_buffer(file.get_length())
		file.close()
	var bom := bytes.size() >= 3 and bytes[0] == 239 and bytes[1] == 187 and bytes[2] == 191
	var content := bytes.slice(3) if bom else bytes
	var text := content.get_string_from_utf8()
	if text.to_utf8_buffer() != content or text.contains(String.chr(0)):
		return failure(".gitignore is not valid UTF-8 text.")
	var rules := text.replace("\r\n", "\n").split("\n")
	var missing := PackedStringArray()
	for rule in IGNORE_RULES:
		if rule not in rules:
			missing.append(rule)
	return {"code": 0, "text": "", "missing": missing, "bytes": bytes, "exists": exists, "bom": bom,
		"newline": "\r\n" if text.contains("\r\n") else "\n"}

func supplement_ignore(root: String, data: Dictionary) -> Dictionary:
	var plan := ignore_plan(root)
	if not success(plan):
		return plan
	if data.get("bytes", PackedByteArray()) != plan["bytes"] or data.get("exists", false) != plan["exists"] or data.get("missing", PackedStringArray()) != plan["missing"]:
		return failure(".gitignore changed since review. Review again.")
	var missing: PackedStringArray = plan["missing"]
	if missing.is_empty():
		return {"code": 0, "text": "Standard Godot ignore rules are already present."}
	var newline: String = plan["newline"]
	var original: PackedByteArray = plan["bytes"]
	var updated := PackedByteArray([239, 187, 191]) if plan["bom"] else PackedByteArray()
	updated.append_array(("# Incline GitTools: standard Godot ignores" + newline + newline.join(missing) + newline + newline).to_utf8_buffer())
	updated.append_array(original.slice(3) if plan["bom"] else original)
	# Stage a same-directory replacement and verify the bytes before rename.
	# Existing custom rules (including negations) retain their exact order.
	var path := root.path_join(".gitignore")
	var temporary := root.path_join(".gitignore.incline-" + str(Time.get_ticks_usec()) + "-" + str(randi()) + ".tmp")
	if FileAccess.file_exists(temporary) or DirAccess.dir_exists_absolute(temporary):
		return failure("Temporary ignore file already exists. Retry.")
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return failure("Unable to prepare .gitignore update.")
	file.store_buffer(updated)
	file.flush()
	file.close()
	if FileAccess.get_file_as_bytes(temporary) != updated:
		DirAccess.remove_absolute(temporary)
		return failure("Could not verify temporary .gitignore. Original unchanged.")
	var latest := ignore_plan(root)
	if not success(latest) or latest["bytes"] != original or latest["exists"] != plan["exists"]:
		DirAccess.remove_absolute(temporary)
		return failure(".gitignore changed during update. Original unchanged.")
	var error := DirAccess.rename_absolute(temporary, path)
	if error != OK:
		DirAccess.remove_absolute(temporary)
		return failure("Unable to replace .gitignore; original was not intentionally removed.")
	return {"code": 0, "text": "Added %d standard ignore rules; existing rules preserved. Already tracked files are not untracked." % missing.size()}

func perform(root: String, action: String, data: Dictionary) -> Dictionary:
	_history_count = clampi(int(data.get("history_count", 12)), 1, 200)
	var result: Dictionary = {"code": 0, "text": ""}
	var before := snapshot(root)
	if action == "refresh":
		return {"result": result, "state": before}
	if not before.get("available", false):
		result = {"code": 1, "text": before["message"]}
	elif action == "setup":
		result = prepare(root, data)
	elif action == "ignore_preview":
		var plan := ignore_plan(root)
		if not success(plan):
			result = plan
		elif plan["missing"].is_empty():
			result = {"code": 0, "text": "All standard Godot ignore rules are already present."}
		else:
			result = {"code": 0, "text": "Review missing ignore rules.", "ignore_review": plan}
	elif action == "ignore_apply":
		result = supplement_ignore(root, data)
	elif not before.get("repo", false):
		result = {"code": 1, "text": "No project repository."}
	elif action == "identity":
		var author_name: String = str(data.get("name", "")).strip_edges()
		var author_email: String = str(data.get("email", "")).strip_edges()
		if author_name.is_empty() or author_email.is_empty() or author_name.contains("\n") or author_email.contains("\n") or author_name.contains("\r") or author_email.contains("\r"):
			result = failure("Enter a nonempty author name and email on a single line.")
		else:
			result = run(root, ["config", "--local", "user.name", author_name])
			if success(result):
				result = run(root, ["config", "--local", "user.email", author_email])
	elif not before.get("head", false):
		result = {"code": 1, "text": "Finish initial setup first."}
	elif action == "commit" or action == "commit_push":
		result = commit_changes(root, data, before)
		if success(result) and action == "commit_push":
			var committed := result
			result = push(root, before)
			result["text"] = str(committed["text"]) + "\n" + str(result["text"])
			result["commit_completed"] = true
	elif action == "push":
		result = push(root, before)
	elif action in ["force_pull", "force_push", "discard_tracked", "clean_preview", "clean_untracked"]:
		result = danger_action(root, action, data, before)
	elif action == "pull" or action == "rebase":
		if str(before["upstream"]).is_empty():
			result = {"code": 1, "text": "No upstream. Push the branch first."}
		else:
			result = run(root, ["pull", "--rebase"] if action == "rebase" else ["pull", "--no-rebase", "--no-edit"])
	elif action == "fetch":
		result = run(root, ["fetch", "--all", "--prune"])
	elif action in ["branch_switch", "branch_stash_switch", "branch_force_switch", "branch_create", "branch_delete"]:
		result = branch_action(root, action, data, before)
	elif action in ["stash", "stash_pop", "stash_apply"]:
		result = stash_action(root, action, data, before)
	elif action == "push_tags":
		if str(before.get("origin", "")).is_empty():
			result = failure("No origin configured. Add a remote first.")
		else:
			result = run(root, ["push", "origin", "--tags"])
	else:
		result = {"code": 1, "text": "Unknown action."}
	return {"result": result, "state": snapshot(root)}

func commit_changes(root: String, data: Dictionary, state: Dictionary) -> Dictionary:
	if not state.get("identity", false):
		return failure("Save your Git author name and email before committing.")
	var amend: bool = bool(data.get("amend", false))
	var message: String = str(data.get("message", "")).strip_edges()
	if not amend and message.is_empty():
		return failure("Enter a commit message.")
	if amend:
		if state.get("head_oid", "") != data.get("head_oid", "") or state.get("branch", "") != data.get("branch", ""):
			return failure("HEAD changed since amend confirmation. Refresh and confirm again.")
		if state.get("branch", "") == "HEAD":
			return failure("Switch to a local branch before amending.")
	var result: Dictionary = {"code": 0, "text": ""}
	var stage := int(data.get("stage", 0))
	if stage == 0:
		result = run(root, ["add", "-A"])
	elif stage == 1:
		result = run(root, ["add", "-u"])
	elif stage != 2:
		return failure("Invalid staging mode.")
	if not success(result):
		return result
	result = clean_index(root)
	if not success(result):
		return result
	if amend:
		if message.is_empty():
			return run(root, ["commit", "--amend", "--no-edit"])
		return run(root, ["commit", "--amend", "-m", message])
	var staged := run(root, ["diff", "--cached", "--quiet"])
	if staged["code"] == 1:
		return run(root, ["commit", "-m", message])
	if staged["code"] == 0:
		return {"code": 0, "text": "No staged changes to commit."}
	return staged

func push(root: String, state: Dictionary) -> Dictionary:
	if state.get("branch", "HEAD") == "HEAD":
		return {"code": 1, "text": "Switch to a local branch before pushing."}
	if not str(state.get("upstream", "")).is_empty():
		return run(root, ["push"])
	if str(state.get("origin", "")).is_empty():
		return {"code": 1, "text": "No origin configured. Add it using Git first."}
	return run(root, ["push", "-u", "origin", state["branch"]])
