-- Proofs for scripts/cut-tag.sh, the whole of the action's logic, and the step in action.yml
-- that runs it.
--
-- Each proof builds a bare "origin" holding the given tags and a clone of it (the workflow's
-- checkout), runs the script in the clone, and reads the outcome from the clone, from origin and
-- from $GITHUB_OUTPUT. Nothing reaches GitHub.
--
-- These proofs replace tests/cut-tag.bats; each bats case is named in a `bats:` comment above
-- the proof that now holds it.
--
-- CUT_TAG_SCRIPT points the suite at another copy of the script (to see a proof go red against a
-- broken version).

local SCRIPT = os.getenv("CUT_TAG_SCRIPT") or (prova.root .. "/scripts/cut-tag.sh")
local V = "docs/design/versioning.md#"
local T = "docs/design/tagging.md#"

-- Hermetic git: no user or system config (signing, hooks, default branch). The seed commits get a
-- fixed identity; the script runs WITHOUT one unless a proof gives it one, as on a fresh runner.
local GIT_ENV = {
  GIT_CONFIG_GLOBAL = "/dev/null",
  GIT_CONFIG_NOSYSTEM = "1",
}
local SEED_ENV = {
  GIT_CONFIG_GLOBAL = "/dev/null",
  GIT_CONFIG_NOSYSTEM = "1",
  GIT_AUTHOR_NAME = "seed",
  GIT_AUTHOR_EMAIL = "seed@example.invalid",
  GIT_COMMITTER_NAME = "seed",
  GIT_COMMITTER_EMAIL = "seed@example.invalid",
}

local function git(dir, args, env)
  local argv = { "git", "-C", dir }
  for _, a in ipairs(args) do argv[#argv + 1] = a end
  local r = shell.run(argv, { env = env or SEED_ENV })
  if r.code ~= 0 then
    error(table.concat(argv, " ") .. " exited " .. r.code .. ": " .. (r.stderr or "") .. (r.stdout or ""))
  end
  return r.stdout
end

local function trim(s) return (s:gsub("%s+$", "")) end

local function lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

local function set(list)
  local out = {}
  for _, v in ipairs(list) do out[v] = true end
  return out
end

-- A repository world. opts.tags: tags origin holds (lightweight, as in the bats suite).
-- opts.version_file: contents of .version-line in the checkout (nil: no file).
local worlds = 0
local function world(t, opts)
  opts = opts or {}
  worlds = worlds + 1
  local root = t:tempdir("world" .. worlds)
  local w = { root = root, origin = root .. "/origin.git", work = root .. "/work", bin = root .. "/bin" }

  shell.run({ "git", "init", "-q", "--bare", "-b", "main", w.origin }, { env = SEED_ENV, check = true })
  local seed = root .. "/seed"
  shell.run({ "git", "init", "-q", "-b", "main", seed }, { env = SEED_ENV, check = true })
  fs.write(seed .. "/go.mod", "module example.invalid/svc\n\ngo 1.23\n")
  git(seed, { "add", "-A" })
  git(seed, { "commit", "-q", "-m", "seed" })
  git(seed, { "remote", "add", "origin", w.origin })
  git(seed, { "push", "-q", "origin", "main" })
  for _, tag in ipairs(opts.tags or {}) do
    git(seed, { "tag", tag })
    git(seed, { "push", "-q", "origin", "refs/tags/" .. tag })
  end

  shell.run({ "git", "clone", "-q", w.origin, w.work }, { env = SEED_ENV, check = true })
  if opts.version_file then
    fs.write(w.work .. "/.version-line", opts.version_file .. "\n")
  end
  fs.mkdir(w.bin)

  -- Pin `date -u +%s` to a fixed epoch; anything else goes to the real date.
  function w.fix_epoch(epoch)
    fs.write(w.bin .. "/date", table.concat({
      "#!/usr/bin/env bash",
      'if [ "$*" = "-u +%s" ]; then echo ' .. epoch .. '; exit 0; fi',
      'PATH="${PATH#*:}" exec date "$@"',
    }, "\n") .. "\n")
    shell.run({ "chmod", "+x", w.bin .. "/date" }, { check = true })
  end

  -- Run the script in the checkout. env: INPUT_* overrides on top of the bats suite's defaults.
  function w.cut(env)
    local output = root .. "/github_output"
    fs.write(output, "")
    local e = {
      PATH = w.bin .. ":" .. (os.getenv("PATH") or "/usr/bin:/bin"),
      GITHUB_OUTPUT = output,
      INPUT_SKIP_PUSH = "true",
      INPUT_VERSION_LEVEL = "patch",
      INPUT_PREFIX = "",
      INPUT_PRE_RELEASE = "false",
      INPUT_VERSION_FILE = ".version-line",
    }
    for k, v in pairs(GIT_ENV) do e[k] = v end
    for k, v in pairs(env or {}) do e[k] = v end
    local r = shell.run({ "bash", SCRIPT }, { cwd = w.work, env = e, merge_stderr = true, timeout = "60s" })
    local out = {}
    for _, l in ipairs(lines(fs.read(output))) do
      local k, v = l:match("^([%w_%-]+)=(.*)$")
      if k then out[k] = v end
    end
    return { code = r.code, log = r.stdout, out = out, raw = fs.read(output) }
  end

  function w.tags() return set(lines(git(w.work, { "tag" }, GIT_ENV))) end
  function w.origin_tags() return set(lines(git(w.origin, { "tag" }, GIT_ENV))) end
  function w.rev(ref) return trim(git(w.work, { "rev-parse", ref }, GIT_ENV)) end

  return w
end

local function opts(covers)
  return { requires = { "bash", "git" }, covers = covers }
end

-- ── the step ─────────────────────────────────────────────────────────────────────────────────

prova.test("action.yml runs the script once, in the working directory, with every input", opts({ T .. "steps-wired" }), function(t)
  local a = fs.read(prova.root .. "/action.yml")
  local _, runs = a:gsub('scripts/cut%-tag%.sh"', "")
  t:expect(runs, "the script runs once"):equals(1)
  for run in a:gmatch("\n        ([^\n]*cut%-tag%.sh[^\n]*)") do
    t:expect(run, "the run line interpolates an expression"):never():contains("${{")
  end
  t:expect(a):contains("id: cut")
  t:expect(a):contains("working-directory: ${{ inputs.working-directory }}")
  for _, var in ipairs({
    "INPUT_VERSION_FILE: ${{ inputs.version-file }}",
    "INPUT_VERSION_LEVEL: ${{ inputs.version-level }}",
    "INPUT_PREFIX: ${{ inputs.prefix }}",
    "INPUT_PRE_RELEASE: ${{ inputs.pre-release }}",
    "INPUT_SKIP_PUSH: ${{ inputs.skip-push }}",
  }) do
    t:expect(a, var):contains(var)
  end
  for _, out in ipairs({ "version", "tag", "base-version", "is-pre-release" }) do
    t:expect(a, out):contains("value: ${{ steps.cut.outputs." .. out .. " }}")
  end
  t:expect(a):contains('version-level:\n    description: "Version level to bump relative to the latest tag: patch, minor, or major"\n    required: false\n    default: "patch"')
  t:expect(a):contains('  version-file:\n')
  t:expect(a):contains('    default: ".version-line"\n  prefix:')
  t:expect(a):contains('  skip-push:\n    description: "Skip pushing the tag to the remote (useful for testing)"\n    required: false\n    default: "false"')
end)

-- ── no version file: the tag is the version ──────────────────────────────────────────────────

-- bats: "no version file and no tags starts the line at v0.0.1"
prova.test("no version file and no tags starts the line at v0.0.1", opts({ V .. "start-at-zero" }), function(t)
  local r = world(t).cut()
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out.tag):equals("v0.0.1")
  t:expect(r.out.version):equals("0.0.1")
end)

-- bats: "no version file bumps the patch of the latest tag"
-- bats: "no version file, minor bump"
-- bats: "no version file, major bump"
prova.test("no version file: the latest tag bumped by version-level", opts({ V .. "tag-is-the-version" }), function(t)
  local r = world(t, { tags = { "v0.3.7" } }).cut()
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out.tag, "patch"):equals("v0.3.8")
  t:expect(world(t, { tags = { "v1.4.9" } }).cut({ INPUT_VERSION_LEVEL = "minor" }).out.tag, "minor"):equals("v1.5.0")
  t:expect(world(t, { tags = { "v1.4.9" } }).cut({ INPUT_VERSION_LEVEL = "major" }).out.tag, "major"):equals("v2.0.0")
  -- The latest is the highest version, not the most recent or the first listed.
  t:expect(world(t, { tags = { "v1.10.0", "v1.9.3", "v1.2.0" } }).cut().out.tag, "version order"):equals("v1.10.1")
end)

-- bats: "an invalid version-level is an error"
prova.test("an invalid version-level is an error and tags nothing", opts({ V .. "invalid-level" }), function(t)
  local w = world(t, { tags = { "v1.0.0" } })
  local r = w.cut({ INPUT_VERSION_LEVEL = "huge" })
  t:expect(r.code):equals(1)
  t:expect(r.log):contains("::error title=Invalid version-level::version-level must be 'patch', 'minor', or 'major' (got 'huge').")
  t:expect(r.raw, "an output was written"):equals("")
  t:expect(w.tags()["v1.0.1"], "a tag was created"):is_nil()
end)

-- ── a version file is a floor ────────────────────────────────────────────────────────────────

-- bats: "patch bump on the current line"
-- bats: "the version file leapfrogs the latest tag and resets the patch"
-- bats: "a version file behind the latest tag does not drag the version backwards"
-- bats: "a three-part version file is accepted, using only major.minor as the floor"
prova.test("the version file is a floor under the tag-derived bump", opts({ V .. "floor" }), function(t)
  local r = world(t, { version_file = "v1.2", tags = { "v1.0.0", "v1.2.3", "v1.2.4" } }).cut()
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out.tag, "on the line"):equals("v1.2.5")
  t:expect(r.out["is-pre-release"]):equals("false")
  t:expect(world(t, { version_file = "v2.0", tags = { "v1.9.9" } }).cut().out.tag, "leapfrog"):equals("v2.0.0")
  t:expect(world(t, { version_file = "v1.3", tags = { "v1.2.7" } }).cut({ INPUT_VERSION_LEVEL = "major" }).out.tag,
    "a bump past the floor wins"):equals("v2.0.0")
  t:expect(world(t, { version_file = "v1.0", tags = { "v3.4.5" } }).cut().out.tag, "behind"):equals("v3.4.6")
  t:expect(world(t, { version_file = "v1.5.9", tags = { "v1.5.2" } }).cut().out.tag, "three parts"):equals("v1.5.3")
  t:expect(world(t, { version_file = "  v4.1 " }).cut().out.tag, "whitespace, no tags"):equals("v4.1.0")
end)

-- bats: "an empty version file is an error, not a silent floor of zero"
-- bats: "a malformed version file is an error"
prova.test("an empty or malformed version file is an error and tags nothing", opts({ V .. "version-file-invalid" }), function(t)
  local w = world(t, { version_file = "", tags = { "v1.0.0" } })
  local r = w.cut()
  t:expect(r.code):equals(1)
  t:expect(r.log):contains("::error title=Empty version file::")
  t:expect(r.raw):equals("")
  t:expect(w.tags()["v1.0.1"]):is_nil()

  for _, bad in ipairs({ "not-a-version", "v1", "v1.2.3.4", "v1.x" }) do
    local m = world(t, { version_file = bad, tags = { "v1.0.0" } })
    local mr = m.cut()
    t:expect(mr.code, bad):equals(1)
    t:expect(mr.log, bad):contains("::error title=Malformed version file::Expected '<prefix><major>.<minor>' (e.g. 'v1.2'), got '" .. bad .. "'.")
    t:expect(m.tags()["v1.0.1"], bad):is_nil()
  end
end)

-- bats: "no commit is created — a Go module has no version file to rewrite"
prova.test("the version file is never written and no commit is made", opts({ V .. "read-only" }), function(t)
  local w = world(t, { version_file = "v1.2", tags = { "v1.2.0" } })
  local before = w.rev("HEAD")
  local r = w.cut()
  t:expect(r.code, r.log):equals(0)
  t:expect(w.rev("HEAD"), "HEAD moved"):equals(before)
  t:expect(fs.read(w.work .. "/.version-line")):equals("v1.2\n")
  t:expect(trim(git(w.work, { "status", "--porcelain" }, GIT_ENV))):equals("?? .version-line")

  local bare = world(t, { tags = { "v1.0.0" } })
  local b = bare.rev("HEAD")
  bare.cut()
  t:expect(bare.rev("HEAD")):equals(b)
  t:expect(trim(git(bare.work, { "status", "--porcelain" }, GIT_ENV)), "the tree is clean"):equals("")
end)

-- ── prefixes ─────────────────────────────────────────────────────────────────────────────────

-- bats: "the prefix is inferred from the version file"
-- bats: "an explicit prefix overrides the version file's"
-- bats: "tags with a different prefix are ignored when computing the latest"
prova.test("the prefix: from the version file, overridden by prefix, v by default", opts({ V .. "prefix" }), function(t)
  t:expect(world(t, { version_file = "release-1.2", tags = { "release-1.2.3" } }).cut().out.tag, "inferred"):equals("release-1.2.4")
  t:expect(world(t, { version_file = "release-1.2", tags = { "v1.2.3", "release-9.9.9" } }).cut({ INPUT_PREFIX = "v" }).out.tag,
    "explicit"):equals("v1.2.4")
  t:expect(world(t, { tags = { "other-5.0.0", "v1.0.0" } }).cut().out.tag, "other prefixes ignored"):equals("v1.0.1")
  t:expect(world(t, { tags = { "v9.0.0", "go-1.0.0" } }).cut({ INPUT_PREFIX = "go-" }).out.tag, "explicit, no file"):equals("go-1.0.1")
  t:expect(world(t, { version_file = "2.3", tags = { "2.3.1", "v7.0.0" } }).cut().out.tag, "a bare number infers no prefix"):equals("2.3.2")
end)

-- ── pre-releases ─────────────────────────────────────────────────────────────────────────────

-- bats: "a pre-release tag carries an epoch suffix and reports base-version"
prova.test("a pre-release tag carries the epoch of the run and reports base-version", opts({ V .. "pre-release" }), function(t)
  local w = world(t, { tags = { "v1.2.3" } })
  local before = os.time()
  local r = w.cut({ INPUT_PRE_RELEASE = "true" })
  local after = os.time()
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out["base-version"]):equals("1.2.4")
  t:expect(r.out["is-pre-release"]):equals("true")
  t:expect(r.out.version):matches("^1%.2%.4%-%d+$")
  t:expect(r.out.tag):equals("v" .. r.out.version)
  local epoch = tonumber(r.out.version:match("%-(%d+)$"))
  t:expect(epoch >= before and epoch <= after, "the suffix is the epoch of the run: " .. epoch):is_true()
  t:expect(w.tags()[r.out.tag], "the pre-release tag exists"):is_true()

  local f = world(t, { tags = { "v1.2.3" } })
  f.fix_epoch(1782043845)
  t:expect(f.cut({ INPUT_PRE_RELEASE = "true" }).out.tag):equals("v1.2.4-1782043845")
end)

-- bats: "pre-release tags never advance the release line"
prova.test("pre-release tags never advance the release line", opts({ V .. "pre-releases-ignored" }), function(t)
  t:expect(world(t, { tags = { "v1.2.3", "v1.2.4-1782043845" } }).cut().out.tag):equals("v1.2.4")
  t:expect(world(t, { tags = { "v1.2.3", "v2.0.0-1782043845", "v1.9.0-rc1" } }).cut({ INPUT_VERSION_LEVEL = "minor" }).out.tag)
    :equals("v1.3.0")
end)

-- ── the tag ──────────────────────────────────────────────────────────────────────────────────

-- bats: "the tag is actually created in the repo"
-- bats: "the tag is annotated, so it carries a message and a tagger"
prova.test("the tag is created, annotated with its message, on HEAD", opts({ T .. "annotated-tag" }), function(t)
  local w = world(t, { tags = { "v1.0.0" } })
  local r = w.cut()
  t:expect(r.code, r.log):equals(0)
  t:expect(w.tags()["v1.0.1"]):is_true()
  t:expect(trim(git(w.work, { "cat-file", "-t", "v1.0.1" }, GIT_ENV))):equals("tag")
  t:expect(trim(git(w.work, { "tag", "-l", "--format=%(contents:subject)", "v1.0.1" }, GIT_ENV))):equals("Release v1.0.1")
  t:expect(w.rev("v1.0.1^{commit}")):equals(w.rev("HEAD"))
end)

prova.test("without a git identity the tagger is github-actions[bot]; an existing one is kept", opts({ T .. "tagger" }), function(t)
  local w = world(t, { tags = { "v1.0.0" } })
  t:expect(w.cut().code):equals(0)
  t:expect(trim(git(w.work, { "tag", "-l", "--format=%(taggername) %(taggeremail)", "v1.0.1" }, GIT_ENV)))
    :equals("github-actions[bot] <github-actions[bot]@users.noreply.github.com>")

  local k = world(t, { tags = { "v1.0.0" } })
  git(k.work, { "config", "user.email", "maintainer@example.invalid" }, GIT_ENV)
  git(k.work, { "config", "user.name", "Maintainer" }, GIT_ENV)
  t:expect(k.cut().code):equals(0)
  t:expect(trim(git(k.work, { "tag", "-l", "--format=%(taggername) %(taggeremail)", "v1.0.1" }, GIT_ENV)))
    :equals("Maintainer <maintainer@example.invalid>")
end)

prova.test("the tag is pushed to origin unless skip-push is true", opts({ T .. "push" }), function(t)
  local w = world(t, { tags = { "v1.0.0" } })
  local r = w.cut({ INPUT_SKIP_PUSH = "false" })
  t:expect(r.code, r.log):equals(0)
  t:expect(w.origin_tags()["v1.0.1"], "origin has the tag"):is_true()
  t:expect(trim(git(w.origin, { "cat-file", "-t", "v1.0.1" }, GIT_ENV)), "origin's tag is annotated"):equals("tag")

  local s = world(t, { tags = { "v1.0.0" } })
  local sr = s.cut({ INPUT_SKIP_PUSH = "true" })
  t:expect(sr.code, sr.log):equals(0)
  t:expect(s.tags()["v1.0.1"]):is_true()
  t:expect(s.origin_tags()["v1.0.1"], "skip-push pushed"):is_nil()
  t:expect(sr.log):contains("Skipping push (skip-push=true)")
end)

prova.test("the latest tag is read from origin, so a tag cut elsewhere counts", opts({ T .. "push", V .. "tag-is-the-version" }), function(t)
  local w = world(t, { tags = { "v1.0.0" } })
  -- Another run tagged v1.0.1 on origin after this checkout was made.
  local other = w.root .. "/other"
  shell.run({ "git", "clone", "-q", w.origin, other }, { env = SEED_ENV, check = true })
  git(other, { "tag", "v1.0.1" })
  git(other, { "push", "-q", "origin", "refs/tags/v1.0.1" })
  local r = w.cut({ INPUT_SKIP_PUSH = "false" })
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out.tag):equals("v1.0.2")
  t:expect(w.origin_tags()["v1.0.2"]):is_true()
end)

prova.test("the outputs: version, base-version, tag and is-pre-release", opts({ T .. "outputs" }), function(t)
  local r = world(t, { version_file = "go-3.1", tags = { "go-3.1.4" } }).cut()
  t:expect(r.code, r.log):equals(0)
  t:expect(r.raw):equals("version=3.1.5\nbase-version=3.1.5\ntag=go-3.1.5\nis-pre-release=false\n")
end)

-- bats: "cutting twice advances the line instead of recreating a tag"
-- bats: "the computed tag never overwrites an existing one"
prova.test("cutting again advances the line and never moves an existing tag", opts({ T .. "never-overwrites" }), function(t)
  local w = world(t, { tags = { "v1.0.0" } })
  t:expect(w.cut().code):equals(0)
  local first = w.rev("v1.0.1")
  t:expect(w.cut().code):equals(0)
  local tags = w.tags()
  t:expect(tags["v1.0.1"]):is_true()
  t:expect(tags["v1.0.2"]):is_true()
  t:expect(w.rev("v1.0.1"), "v1.0.1 was rewritten"):equals(first)
end)

-- Not reachable in the bats suite: the computed tag already exists. A pre-release cut in the same
-- second as an earlier one computes the same tag, so the fixed epoch reaches the guard.
prova.test("when the computed tag already exists, the step fails and changes nothing", opts({ T .. "never-overwrites" }), function(t)
  local w = world(t, { tags = { "v1.2.3" } })
  w.fix_epoch(1782043845)
  t:expect(w.cut({ INPUT_PRE_RELEASE = "true" }).code):equals(0)
  local first = w.rev("v1.2.4-1782043845")
  local r = w.cut({ INPUT_PRE_RELEASE = "true", INPUT_SKIP_PUSH = "false" })
  t:expect(r.code):equals(1)
  t:expect(r.log):contains("::error title=Tag already exists::Tag 'v1.2.4-1782043845' already exists.")
  t:expect(r.raw, "an output was written"):equals("")
  t:expect(w.rev("v1.2.4-1782043845")):equals(first)
  t:expect(w.origin_tags()["v1.2.4-1782043845"], "pushed after failing"):is_nil()
end)
