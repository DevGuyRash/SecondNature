#!/usr/bin/env python3
"""Build the Workshop-layout archive from a commit, never from the working tree.

  python3 tools/build.py [--output dist/KnoxAtlas.zip] [--ref HEAD]
  python3 tools/build.py --selftest

The files are what tools/package.py ships, taken from `git archive` of the commit (HEAD by
default) and checked by its inspect, so nothing uncommitted, ignored or generated can get
into a release; a working tree with changes is only noted. The same commit always gives the
same bytes. --selftest builds in a clone of HEAD that has an uncommitted file and a changed
one, and checks that neither got in and that every file is the commit's.
"""
import argparse, hashlib, io, pathlib, shutil, subprocess, sys, tempfile, zipfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import package  # noqa: E402

ROOT = package.ROOT
STAMP = (2026, 1, 1, 0, 0, 0)


def shipped(ref):
    """The files of `ref` that ship (path -> bytes), its commit, and what package.py finds wrong with them."""
    tar, commit = package.archive(ref)
    files, problems = {}, []
    for member in tar.getmembers():
        if member.isfile() and package.SHIPPED.match(member.name):
            files[member.name] = tar.extractfile(member).read()
        elif (member.issym() or member.islnk()) and package.SHIPPED.match(member.name):
            problems.append(f"{member.name} is a link")
    changelog = subprocess.run(["git", "show", f"{ref}:CHANGELOG.md"], cwd=ROOT, capture_output=True, text=True).stdout
    package.inspect(files, changelog, problems.append)
    return files, commit, problems


def zipped(files):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w", zipfile.ZIP_DEFLATED) as archive:
        for name in sorted(files):
            info = zipfile.ZipInfo("KnoxAtlas/" + name, STAMP)
            info.external_attr = 0o644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, files[name])
    return data.getvalue()


def build(output, ref):
    files, commit, problems = shipped(ref)
    for p in problems:
        print("PROBLEM", p)
    if problems:
        print(f"not built: {len(problems)} problem(s) in {commit[:12]}")
        return 1
    dirty = subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    if dirty and ref == "HEAD":
        print("note: the working tree has changes that are not committed; they are not in the archive")
    data = zipped(files)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(data)
    print(f"{output}  {len(data):,} bytes  {len(files)} files from {commit[:12]}  sha256 {hashlib.sha256(data).hexdigest()}")
    return 0


def selftest():
    """Builds in a clone of HEAD with an uncommitted file and a changed one; the archive must be the commit's."""
    here = pathlib.Path(__file__).resolve()
    with tempfile.TemporaryDirectory() as scratch:
        clone = pathlib.Path(scratch) / "clone"
        subprocess.run(["git", "clone", "--quiet", "--shared", str(ROOT), str(clone)], check=True, capture_output=True)
        # This build.py and package.py, whatever HEAD holds of them (they do not ship).
        for name in ("build.py", "package.py"):
            shutil.copy(here.parent / name, clone / "tools" / name)
        planted = "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Uncommitted.lua"
        (clone / planted).write_text("return 'not committed'\n")
        changed = "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Util.lua"
        committed = (clone / changed).read_bytes()
        (clone / changed).write_bytes(committed + b"\n-- changed, not committed\n")
        out = pathlib.Path(scratch) / "out.zip"
        run = subprocess.run([sys.executable, str(clone / "tools/build.py"), "--output", str(out)], cwd=clone, capture_output=True, text=True)
        missed = []
        if run.returncode or not out.is_file():
            missed.append(f"the build failed: {(run.stdout + run.stderr).strip()}")
        else:
            with zipfile.ZipFile(out) as z:
                names = {n.removeprefix("KnoxAtlas/"): z.read(n) for n in z.namelist()}
            listed = subprocess.run(["git", "ls-files"], cwd=clone, capture_output=True, text=True, check=True).stdout.split()
            want = {n for n in listed if package.SHIPPED.match(n)}
            if planted in names:
                missed.append("an uncommitted file is in the archive")
            if names.get(changed) != committed:
                missed.append("a changed file is in the archive as changed, not as committed")
            if set(names) != want:
                missed.append(f"the archive's files are not the commit's shipped files: {sorted(set(names) ^ want)[:5]}")
            for n in want & set(names):
                blob = subprocess.run(["git", "show", f"HEAD:{n}"], cwd=clone, capture_output=True, check=True).stdout
                if names[n] != blob:
                    missed.append(f"{n} is not the commit's")
            if "not committed" not in run.stdout:
                missed.append("the changes in the working tree were not noted")
    print("build self-test: " + ("an uncommitted and a changed file stayed out; the archive is the commit's" if not missed else "; ".join(missed)))
    return 1 if missed else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--output", type=pathlib.Path, default=ROOT / "dist/KnoxAtlas.zip")
    parser.add_argument("--ref", default="HEAD")
    parser.add_argument("--selftest", action="store_true", help="check that nothing uncommitted gets in, and build nothing here")
    args = parser.parse_args()
    if args.selftest:
        return selftest()
    return build(args.output, args.ref)


if __name__ == "__main__":
    sys.exit(main())
