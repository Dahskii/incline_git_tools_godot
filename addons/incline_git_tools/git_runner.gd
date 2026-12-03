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
	var author := run(root, ["var", "GIT_AUTHOR_IDENT"])
	var committer := run(root, ["var", "GIT_COMMITTER_IDENT"])
	return {"available": true, "repo": true, "head": success(head), "branch": branch["text"] if success(branch) else "HEAD",
		"upstream": upstream["text"] if success(upstream) else "", "origin": origin["text"] if success(origin) else "",
		"status": status["text"] if success(status) else "Status unavailable.", "history": history["text"] if success(history) else "",
		"identity": success(author) and success(committer), "message": version["text"]}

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

static func prepare(root: String, url: String, name: String, email: String) -> Dictionary:
	var before := snapshot(root)
	if not before.get("available", false):
		return {"code": 1, "text": before["message"]}
	if before.get("head", false):
		return {"code": 1, "text": "Local commits already exist. Use normal push/pull."}
	if not valid_remote(url):
		return {"code": 1, "text": "Enter an HTTPS or SSH URL without embedded credentials."}
	if before.get("repo", false) and not str(before.get("origin", "")).is_empty() and before["origin"] != url:
		return {"code": 1, "text": "Origin differs. Existing origin will not be replaced."}
	var remote := run(root, ["ls-remote", "--refs", url])
	if not success(remote):
		return remote
	if not str(remote["text"]).is_empty():
		return {"code": 1, "text": "Remote has existing refs. This first build only connects empty remotes; clone the remote externally or wait for existing-history setup."}
	var result: Dictionary
	if not before.get("repo", false):
		result = run(root, ["init", "-b", "main"])
		if not success(result):
			return result
	if str(before.get("origin", "")).is_empty():
		result = run(root, ["remote", "add", "origin", url])
		if not success(result):
			return result
	if not name.is_empty() and not email.is_empty():
		result = run(root, ["config", "--local", "user.name", name])
		if not success(result):
			return result
		result = run(root, ["config", "--local", "user.email", email])
		if not success(result):
			return result
	if not snapshot(root).get("identity", false):
		return {"code": 1, "text": "Enter Git author name and email, then resume setup."}
	var ignore_error := write_ignore(root)
	if not ignore_error.is_empty():
		return {"code": 1, "text": ignore_error}
	# Existing ignore files are respected, but generated Godot data must not be staged.
	var ignored := run(root, ["check-ignore", "-q", "--", ".godot/"])
	if not success(ignored):
		return {"code": 1, "text": "Add /.godot/ to your existing .gitignore before continuing."}
	# Refuse staged generated data or nested gitlinks.
	result = run(root, ["ls-files", "--stage"])
	if not success(result):
		return result
	for line in str(result["text"]).split("\n"):
		if line.begins_with("160000 ") or line.contains("\t.godot/"):
			return {"code": 1, "text": "Index contains a nested repository or generated Godot data. Review it externally."}
	result = run(root, ["add", "-A"])
	if not success(result):
		return result
	result = run(root, ["ls-files", "--stage"])
	if not success(result):
		return result
	for line in str(result["text"]).split("\n"):
		if line.begins_with("160000 ") or line.contains("\t.godot/"):
			return {"code": 1, "text": "Unsafe staged content detected. Review the index before committing."}
	result = run(root, ["commit", "-m", "Initial Godot project commit"])
	if not success(result):
		return result
	var branch := run(root, ["symbolic-ref", "--quiet", "--short", "HEAD"])
	if not success(branch):
		return branch
	return run(root, ["push", "-u", "origin", branch["text"]])

static func perform(root: String, action: String, data: Dictionary) -> Dictionary:
	var result: Dictionary = {"code": 0, "text": ""}
	var before := snapshot(root)
	if action == "refresh":
		return {"result": result, "state": before}
	if not before.get("available", false):
		result = {"code": 1, "text": before["message"]}
	elif action == "setup":
		result = prepare(root, data["url"], data["name"], data["email"])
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
