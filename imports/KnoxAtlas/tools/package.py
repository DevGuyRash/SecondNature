#!/usr/bin/env python3
"""Builds the Workshop folder from a clean checkout and checks what is in it (REL-07).

  python3 tools/package.py OUTPUT_FOLDER [--ref HEAD]

The files come from `git archive` of the commit (HEAD by default), never from the
working tree, so nothing uncommitted, ignored or generated can get in. OUTPUT_FOLDER
must not exist or be empty; the folder for the Workshop is OUTPUT_FOLDER/KnoxAtlas.
Checked:

  - only what ships: workshop.txt, preview.png and Contents/mods/KnoxAtlas/{42,common};
    nothing of lab/, tests/, tools/, docs/ or the repository's own notes;
  - the 42 layout as the game reads it (ZomboidFileSystem.getAllModFoldersAux and
    getModVersionDirName, javap): the mod folder has a version folder named for a game
    version, here 42, holding mod.info; executable Lua only under media/lua/client;
  - mod.info: id is the folder's name, name, modversion (the CHANGELOG's top version),
    versionMin 42.x, and any poster= or icon= file is there;
  - workshop.txt: version=1, a numeric id, a title, and the Build 42 tag;
  - no text file names a home folder or holds a private key.

Prints a manifest (sha256, size, path) and a hash of the manifest: the same commit
always gives the same hash.
"""
import argparse, hashlib, io, pathlib, re, subprocess, sys, tarfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
MOD = "Contents/mods/KnoxAtlas"
SHIPPED = re.compile(r"^(workshop\.txt|preview\.png|Contents/mods/KnoxAtlas/(42|common)/.+)$")
NEVER = ("lab/", "tests/", "tools/", "docs/", ".github/", "PRD.md", "AGENTS.md", "CHANGELOG.md", "README.md", ".gitignore", "art/")
IN_42 = re.compile(r"^42/(mod\.info|media/lua/client/.+\.lua|media/lua/shared/Translate/[A-Z]+/\w+\.json|media/.+\.(png|txt))$")
TEXT = (".lua", ".json", ".txt", ".info", ".md")
SECRETS = [(re.compile(r"/home/\w+|/Users/\w+|[A-Za-z]:\\\\Users\\\\"), "a home folder"),
           (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"), "a private key")]


def fail(problems, text):
    problems.append(text)
    print("PROBLEM", text)


def archive(ref):
    tar = subprocess.run(["git", "archive", "--format=tar", ref], cwd=ROOT, capture_output=True, check=True).stdout
    commit = subprocess.run(["git", "rev-parse", ref], cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()
    return tarfile.open(fileobj=io.BytesIO(tar)), commit


def keyvalues(text):
    out = {}
    for line in text.splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def inspect(files, changelog, fail):
    """Calls fail(text) for each thing wrong with the files (path -> bytes) of a package."""
    for name in files:
        if any(name.startswith(n) or ("/" + n) in name for n in NEVER):
            fail(f"{name} is not shipped")
        if name.startswith(MOD + "/42/") and not IN_42.match(name[len(MOD) + 1:]):
            fail(f"{name} is not a file the 42 folder may hold")
        if name.endswith(".lua") and "/media/lua/client/" not in name:
            fail(f"{name}: executable code must be client-only")
        if name.endswith(TEXT):
            text = files[name].decode("utf-8", errors="replace")
            for pattern, what in SECRETS:
                if pattern.search(text):
                    fail(f"{name} names {what}")

    # The layout the game reads.
    for need in ("workshop.txt", "preview.png", MOD + "/42/mod.info", MOD + "/42/media/lua/client/KnoxAtlas.lua"):
        if need not in files:
            fail(f"{need} is missing")
    versions = {n.split("/")[3] for n in files if n.startswith(MOD + "/")} - {"common"}
    if versions != {"42"}:
        fail(f"version folders {sorted(versions)}; expected only 42")
    info = keyvalues(files.get(MOD + "/42/mod.info", b"").decode())
    top = re.search(r"^## (\S+)", changelog, re.M)
    if info.get("id") != "KnoxAtlas":
        fail(f"mod.info id is {info.get('id')!r}, not the folder's name KnoxAtlas")
    if not info.get("name"):
        fail("mod.info has no name")
    if not top or info.get("modversion") != top.group(1):
        fail(f"mod.info modversion {info.get('modversion')!r} is not the CHANGELOG's top version {top and top.group(1)!r}")
    lua = files.get(MOD + "/42/media/lua/client/KnoxAtlas.lua", b"").decode()
    said = re.search(r'version = "([^"]+)"', lua)
    if not said or said.group(1) != info.get("modversion"):
        fail(f"KnoxAtlas.lua says version {said and said.group(1)!r}, mod.info {info.get('modversion')!r}")
    if not re.match(r"^42(\.\d+)*$", info.get("versionMin", "")):
        fail(f"mod.info versionMin {info.get('versionMin')!r} is not 42.x")
    for key in ("poster", "icon"):
        if info.get(key) and MOD + "/42/" + info[key] not in files and MOD + "/common/" + info[key] not in files:
            fail(f"mod.info {key}={info[key]} is not in the package")
    workshop = keyvalues(files.get("workshop.txt", b"").decode())
    if workshop.get("version") != "1" or not workshop.get("id", "").isdigit() or not workshop.get("title"):
        fail("workshop.txt needs version=1, a numeric id and a title")
    if "Build 42" not in workshop.get("tags", "").split(";"):
        fail("workshop.txt is not tagged Build 42")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("output", type=pathlib.Path, nargs="?")
    parser.add_argument("--selftest", action="store_true", help="check that planted faults are caught, and build nothing")
    parser.add_argument("--ref", default="HEAD")
    parser.add_argument("--quiet", action="store_true", help="the summary only, not every file")
    args = parser.parse_args()
    if args.selftest:
        return selftest()
    if not args.output:
        parser.error("give an output folder")
    out = args.output.resolve()
    if out.exists() and any(out.iterdir()):
        sys.exit(f"{out} is not empty; give a new folder")
    problems = []
    tar, commit = archive(args.ref)
    dirty = subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    if dirty and args.ref == "HEAD":
        print("note: the working tree has changes that are not committed; they are not in the package")

    files = {}
    for member in tar.getmembers():
        if member.isfile() and SHIPPED.match(member.name):
            files[member.name] = tar.extractfile(member).read()
        elif member.issym() or member.islnk():
            if SHIPPED.match(member.name):
                fail(problems, f"{member.name} is a link")
    changelog = subprocess.run(["git", "show", f"{args.ref}:CHANGELOG.md"], cwd=ROOT, capture_output=True, text=True).stdout
    inspect(files, changelog, lambda text: fail(problems, text))

    # Write it out and read it back.
    folder = out / "KnoxAtlas"
    for name, data in sorted(files.items()):
        path = folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    written = sorted(p.relative_to(folder).as_posix() for p in folder.rglob("*") if p.is_file())
    if written != sorted(files) or any((folder / n).read_bytes() != files[n] for n in files):
        fail(problems, "the folder written is not what was read from the archive")

    lines = [f"{hashlib.sha256(files[n]).hexdigest()}  {len(files[n]):>8}  {n}" for n in sorted(files)]
    manifest = "\n".join(lines) + "\n"
    (out / "MANIFEST.txt").write_text(f"commit {commit}\n" + manifest)
    if not args.quiet:
        print(manifest, end="")
    total = sum(len(d) for d in files.values())
    print(f"{folder}: {len(files)} files, {total:,} bytes, from {commit[:12]}; manifest sha256 {hashlib.sha256(manifest.encode()).hexdigest()}")
    print("ok" if not problems else f"{len(problems)} problem(s)")
    return 1 if problems else 0


def selftest():
    """Each planted fault, put into the package of HEAD, must be caught."""
    tar, _ = archive("HEAD")
    good = {m.name: tar.extractfile(m).read() for m in tar.getmembers() if m.isfile() and SHIPPED.match(m.name)}
    changelog = subprocess.run(["git", "show", "HEAD:CHANGELOG.md"], cwd=ROOT, capture_output=True, text=True).stdout
    found = []
    inspect(good, changelog, found.append)
    if found:
        print("the package of HEAD itself has problems:", found)
        return 1
    info = good[MOD + "/42/mod.info"].decode()
    # What is planted, and words of the problem that must be said about it.
    planted = {
        "server Lua": ({MOD + "/42/media/lua/server/X.lua": b"return 1"}, "client-only"),
        "a lab file inside the mod": ({MOD + "/42/media/lua/client/lab/AtlasLab.lua": b"return 1"}, "is not shipped"),
        "a test file inside the mod": ({MOD + "/42/media/lua/client/tests/run.lua": b"return 1"}, "is not shipped"),
        "a home folder in a file": ({MOD + "/42/media/lua/client/KnoxAtlas/Paths.lua": b'local p = "/home/someone/Zomboid"'}, "a home folder"),
        "a second version folder": ({MOD + "/41/mod.info": info.encode()}, "version folders"),
        "a wrong modversion": ({MOD + "/42/mod.info": info.replace("modversion=", "modversion=9").encode()}, "modversion"),
        "a wrong id": ({MOD + "/42/mod.info": info.replace("id=KnoxAtlas", "id=Other").encode()}, "mod.info id"),
        "no mod.info": ({MOD + "/42/mod.info": None}, "mod.info is missing"),
        "a poster that is not there": ({MOD + "/42/mod.info": (info + "\nposter=poster.png\n").encode()}, "poster=poster.png"),
        "no Build 42 tag": ({"workshop.txt": good["workshop.txt"].replace(b"Build 42;", b"")}, "Build 42"),
        "a private key": ({"workshop.txt": good["workshop.txt"] + b"\n-----BEGIN RSA PRIVATE KEY-----\n"}, "private key"),
    }
    missed = []
    for what, (change, said) in planted.items():
        files = dict(good)
        for k, v in change.items():
            if v is None:
                files.pop(k, None)
            else:
                files[k] = v
        caught = []
        inspect(files, changelog, caught.append)
        if not any(said in c for c in caught):
            missed.append(f"{what} (said: {caught})")
    print(f"package self-test: {len(planted) - len(missed)} of {len(planted)} planted faults caught" + (f"; missed: {missed}" if missed else ""))
    return 1 if missed else 0


if __name__ == "__main__":
    sys.exit(main())
