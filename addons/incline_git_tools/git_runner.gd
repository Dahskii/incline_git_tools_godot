@tool
extends RefCounted

# No shell, no command interpolation. All Git work runs in a worker thread.
static func run(root: String, args: Array) -> Dictionary:
	var argv := PackedStringArray(["-C", root, "-c", "protocol.ext.allow=never", "-c", "protocol.file.allow=never", "-c", "core.quotepath=false"])
	for arg in args:
		argv.append(str(arg))
	var output: Array = []
	var code := OS.execute("git", argv, output, true, false)
	return {"code": code, "text": "".join(PackedStringArray(output)).strip_edges()}

static func success(result: Dictionary) -> bool:
	return int(result["code"]) == 0

static func normalized(path: String) -> String:
	var value := path.replace("\\", "/").simplify_path().trim_suffix("/")
	return value.to_lower() if OS.get_name() == "Windows" else value

static func snapshot(root: String) -> Dictionary:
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
	var status := run(root, ["status", "--porcelain=v1", "-b"])
	var history := run(root, ["log", "--oneline", "-n", "12"])
	var branches := run(root, ["for-each-ref", "--format=%(refname:strip=2)", "refs/heads/"])
	var stashes := run(root, ["stash", "list", "--format=%gd%x09%H%x09%gs"])
	var author := run(root, ["var", "GIT_AUTHOR_IDENT"])
	var committer := run(root, ["var", "GIT_COMMITTER_IDENT"])
	return {"available": true, "repo": true, "head": success(head), "branch": branch["text"] if success(branch) else "HEAD",
		"upstream": upstream["text"] if success(upstream) else "", "origin": origin["text"] if success(origin) else "",
		"status": status["text"] if success(status) else "Status unavailable.", "history": history["text"] if success(history) else "",
		"branches": str(branches["text"]).split("\n", false) if success(branches) else PackedStringArray(),
		"stashes": parse_stashes(str(stashes["text"])) if success(stashes) else [],
		"identity": success(author) and success(committer), "message": version["text"]}

static func parse_stashes(output: String) -> Array:
	var entries: Array = []
	for line in output.split("\n", false):
		var fields := line.split("\t", true, 2)
		if fields.size() == 3 and fields[0].begins_with("stash@{"):
			entries.append({"ref": fields[0], "oid": fields[1], "label": fields[0] + ": " + fields[2]})
	return entries

static func valid_branch(root: String, name: String) -> bool:
	if name.is_empty() or name.begins_with("-") or name == "HEAD" or name.contains("\n") or name.contains("\r"):
		return false
	return success(run(root, ["check-ref-format", "refs/heads/" + name]))

static func branch_action(root: String, action: String, data: Dictionary, state: Dictionary) -> Dictionary:
	var name: String = str(data.get("branch", ""))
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
	if action == "branch_switch":
		return run(root, ["switch", "--no-guess", "--", name])
	# Git's ordinary merged-branch check is retained. Never use -D here.
	return run(root, ["branch", "-d", "--", name])

static func stash_action(root: String, action: String, data: Dictionary, state: Dictionary) -> Dictionary:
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

static func remote_plan(root: String, revision: String) -> Dictionary:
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

static func clean_index(root: String) -> Dictionary:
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

static func prepare(root: String, data: Dictionary) -> Dictionary:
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
	var target := "main"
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
			elif "main" in heads:
				target = "main"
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

static func perform(root: String, action: String, data: Dictionary) -> Dictionary:
	var result: Dictionary = {"code": 0, "text": ""}
	var before := snapshot(root)
	if action == "refresh":
		return {"result": result, "state": before}
	if not before.get("available", false):
		result = {"code": 1, "text": before["message"]}
	elif action == "setup":
		result = prepare(root, data)
	elif not before.get("repo", false):
		result = {"code": 1, "text": "No project repository."}
	elif action == "identity":
		result = run(root, ["config", "--local", "user.name", data["name"]])
		if success(result):
			result = run(root, ["config", "--local", "user.email", data["email"]])
	elif not before.get("head", false):
		result = {"code": 1, "text": "Finish initial setup first."}
	elif action == "commit" or action == "commit_push":
		var stage: int = data["stage"]
		if stage == 0:
			result = run(root, ["add", "-A"])
		elif stage == 1:
			result = run(root, ["add", "-u"])
		if success(result):
			result = clean_index(root)
		if success(result):
			var staged := run(root, ["diff", "--cached", "--quiet"])
			if staged["code"] == 1:
				result = run(root, ["commit", "-m", data["message"]])
			elif staged["code"] == 0:
				result = {"code": 0, "text": "No staged changes to commit."}
			else:
				result = staged
		if success(result) and action == "commit_push":
			result = push(root, before)
	elif action == "push":
		result = push(root, before)
	elif action == "pull" or action == "rebase":
		if str(before["upstream"]).is_empty():
			result = {"code": 1, "text": "No upstream. Push the branch first."}
		else:
			result = run(root, ["pull", "--rebase" if action == "rebase" else "--no-edit"])
	elif action == "fetch":
		result = run(root, ["fetch", "--all", "--prune"])
	elif action in ["branch_switch", "branch_create", "branch_delete"]:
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

static func push(root: String, state: Dictionary) -> Dictionary:
	if state.get("branch", "HEAD") == "HEAD":
		return {"code": 1, "text": "Switch to a local branch before pushing."}
	if not str(state.get("upstream", "")).is_empty():
		return run(root, ["push"])
	if str(state.get("origin", "")).is_empty():
		return {"code": 1, "text": "No origin configured. Add it using Git first."}
	return run(root, ["push", "-u", "origin", state["branch"]])
