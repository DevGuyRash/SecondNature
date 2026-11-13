#!/usr/bin/env python3
"""Check live-driver boundaries in process without external commands or process reads."""

import ast
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import stat
import sys
import tempfile
from types import SimpleNamespace
from unittest import mock
import zipfile
import zlib

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
PREFIX = "KnoxAtlas/Contents/mods/KnoxAtlas/"


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


def require(value, message):
    if not value:
        raise AssertionError(message)


def refused(operation, message, errors=(ValueError,)):
    try:
        operation()
    except errors:
        return
    raise AssertionError(message)


def archive(path, entries):
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as package:
        for name, data in entries:
            package.writestr(PREFIX + name if isinstance(name, str) else name, data)
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_archives(work, probe):
    path = work / "bounded.zip"
    entries = [("42/mod.info", "id=KnoxAtlas\n"), ("42/content", "abc")]
    sha = archive(path, entries)
    require(probe.archive_files(path, sha) == {name: data.encode() for name, data in entries}, "ordinary frozen archive preserves its exact declared file bytes")
    cases = [("compressed_bytes", path.stat().st_size - 1), ("members", 1), ("member_bytes", 12), ("expanded_bytes", 14)]
    for field, limit in cases:
        with mock.patch.dict(probe.ARCHIVE_LIMITS, {field: limit}):
            refused(lambda: probe.archive_files(path, sha), "archive must enforce " + field)
    refused(lambda: probe.archive_files(path, "0" * 64), "a wrong frozen digest must fail")
    conflicts = [
        [("42/x", "x"), ("42/x/child", "y")],
        [("42/x/child", "y"), ("42/x", "x")],
        [("42/x", "x"), ("42/x/", "")],
        [("42/x/", ""), ("42/x", "x")],
        [("42/x", "x"), ("42/./x", "y")],
        [("../../escape", "x")],
        [("/absolute", "x")],
        [("42\\windows", "x")],
    ]
    for index, extra in enumerate(conflicts):
        target = work / f"ambiguous-{index}.zip"
        expected = archive(target, [("42/mod.info", "id=KnoxAtlas\n")] + extra)
        refused(lambda: probe.archive_files(target, expected), "ambiguous archive must fail before any installation")
    for kind in (stat.S_IFLNK, stat.S_IFIFO, stat.S_IFSOCK, stat.S_IFCHR, stat.S_IFBLK):
        info = zipfile.ZipInfo(PREFIX + "42/special")
        info.create_system = 3
        info.external_attr = (kind | 0o600) << 16
        expected = archive(path, [("42/mod.info", "id=KnoxAtlas\n"), (info, "special")])
        refused(lambda: probe.archive_files(path, expected), "special Unix archive members must fail")
    info = SimpleNamespace(filename=PREFIX + "42/mod.info", orig_filename=PREFIX + "42/mod.info", file_size=1, external_attr=0, flag_bits=0, is_dir=lambda: False)
    package = mock.MagicMock()
    package.__enter__.return_value = package
    package.infolist.return_value = [info]
    package.open.return_value.__enter__.return_value = io.BytesIO(b"five!")
    with mock.patch.object(probe.zipfile, "ZipFile", return_value=package), mock.patch.dict(probe.ARCHIVE_LIMITS, {"member_bytes": 4}):
        refused(lambda: probe.archive_files(path, expected), "actual expanded reads must be bounded even when declared metadata understates the bytes")


def fixture_store(cache, changes=None, *, deleted=False):
    payload = b'{"values":{"enabled":true}}'
    scope = '{"id":"native-envelope-oracle"}'
    directory = cache / "Lua/KnoxAtlas/private" / f"{zlib.adler32(scope.encode()):08x}-{len(scope)}"
    directory.mkdir(parents=True, exist_ok=True)
    segment = directory / "settings.a.001.part.txt"
    segment.write_bytes(payload)
    envelope = {"format": "knoxatlas-store", "formatVersion": 1, "scope": scope, "kind": "settings", "generation": 1, "bytes": len(payload), "checksum": f"{zlib.adler32(payload):08x}", "segments": [{"path": str(segment.relative_to(cache / "Lua")), "bytes": len(payload), "checksum": f"{zlib.adler32(payload):08x}"}]}
    if deleted:
        envelope = {key: envelope[key] for key in ("format", "formatVersion", "scope", "kind", "generation")}
        envelope["deleted"] = True
    envelope.update(changes or {})
    (directory / "settings.a.json").write_text(json.dumps(envelope))


def check_envelopes(work, reader):
    cache = work / "storage"
    fixture_store(cache)
    valid = reader.read_store(cache, strict=True)
    require(len(valid["latest"]) == 1 and next(iter(valid["latest"].values()))["payload"] == {"values": {"enabled": True}}, "native v1 envelope with no encoding is readable")
    baseline = {"phase": "before_launch", "privateStore": valid}
    key = next(iter(valid["latest"]))
    expected = [{"key": key, "path": ["values", "enabled"], "source": "literal independent native-format fixture contains enabled=true", "value": True}]
    for version in (False, True, 0, 1.0, "1", None, 2):
        fixture_store(cache, {"formatVersion": version})
        refused(lambda: reader.read_store(cache, strict=True), "private formatVersion must be the supported non-Boolean integer")
    for encoding in (None, False, True, "unsupported-future", {}, []):
        fixture_store(cache, {"encoding": encoding})
        observed = reader.read_store(cache)
        require(observed["errors"] and not observed["latest"], "every present private payload encoding must be rejected")
        refused(lambda: reader.compare_state(baseline, {"phase": "closed_offline", "privateStore": observed}, expected), "unsupported encoding must never produce a closed semantic pass")
        fixture_store(cache, {"encoding": encoding}, deleted=True)
        tombstone = reader.read_store(cache, strict=True)
        require(next(iter(tombstone["latest"].values()))["manifest"]["deleted"] is True, "native tombstone return precedes its encoding guard")
    fixture_store(cache)
    require(reader.compare_state(baseline, {"phase": "closed_offline", "privateStore": reader.read_store(cache, strict=True)}, expected)[0]["result"] == "equal", "valid closed private data retains its semantic comparison")


def install_state(work, driver, name, archive_path, sha):
    state = work / name
    state.mkdir()
    evidence = state / "proof"
    evidence.mkdir()
    caches = {role: state / role for role in ("client", "server")}
    files = driver.PROBE.archive_files(archive_path, sha)
    for cache in caches.values():
        driver.PROBE.install_files(files, cache / "mods/KnoxAtlas")
        (cache / ".knoxatlas-launch.lock").touch()
        (cache / "native-cache-preserved").write_bytes(b"independent saved native content")
    manifest = {"schema_version": 1, "state": str(state), "game": str(work), "processes": {}, "archive": str(archive_path), "archive_sha256": sha, "caches": {role: str(cache) for role, cache in caches.items()}, "evidence": str(evidence), "mod_id": "KnoxAtlas", "installed_files": {role: driver.PROBE.tree_files(cache / "mods/KnoxAtlas") for role, cache in caches.items()}}
    driver.PROBE.write_json(state / "probe.json", manifest)
    return state, caches


def complete_fixture(state, generation):
    for name in ("display.json", "launch.json", "result.json", "finish.json"):
        (state / name).write_text(json.dumps({"fixtureCompletedRun": generation}))


def tree_bytes(path):
    return {str(item.relative_to(path)): item.read_bytes() for item in path.rglob("*") if item.is_file()}


def check_installs(work, driver):
    a, b = work / "a.zip", work / "b.zip"
    sha_a = archive(a, [("42/mod.info", "id=KnoxAtlas\nname=A\n")])
    sha_b = archive(b, [("42/mod.info", "id=KnoxAtlas\nname=B\n")])
    state, caches = install_state(work, driver, "history", a, sha_a)
    snapshots = []
    for generation, (path, sha) in enumerate(((b, sha_b), (a, sha_a), (b, sha_b), (a, sha_a)), 1):
        complete_fixture(state, generation)
        result = driver.install(SimpleNamespace(archive=path, archive_sha256=sha), state)
        snapshot = Path(result["previous_evidence"])
        snapshots.append(snapshot)
        require(json.loads((snapshot / "finish.json").read_text())["fixtureCompletedRun"] == generation, "each unique snapshot preserves its original completed run")
        require(all((cache / "native-cache-preserved").read_bytes() == b"independent saved native content" for cache in caches.values()), "repeated replacement preserves unrelated native cache bytes")
        require(all(not list((cache / "mods").glob("KnoxAtlas.*")) for cache in caches.values()), "successful replacement leaves no staging or backup")
    require(len(set(snapshots)) == 4 and len(list((state / "proof").iterdir())) == 4, "A to B to A to B history never overwrites an earlier snapshot")
    state, caches = install_state(work, driver, "rollback", a, sha_a)
    complete_fixture(state, 1)
    original = tree_bytes(state)
    install_files = driver.PROBE.install_files
    calls = []
    def fail_second(files, target):
        calls.append(target)
        install_files(files, target)
        if len(calls) == 2:
            raise OSError("independent injected second-role staging failure")
    with mock.patch.object(driver.PROBE, "install_files", side_effect=fail_second):
        refused(lambda: driver.install(SimpleNamespace(archive=b, archive_sha256=sha_b), state), "partial staging must fail", errors=(OSError,))
    require(tree_bytes(state) == original and not list(state.rglob("KnoxAtlas.staging")), "failed staging restores all bytes and removes every staging directory and reserved snapshot")
    token = "7-fixed"
    reserved = state / "proof" / ("completed-" + sha_a[:12] + "-" + token)
    reserved.mkdir()
    before = tree_bytes(state)
    with mock.patch.object(driver.time, "time_ns", return_value=7), mock.patch.object(driver.secrets, "token_hex", return_value="fixed"), mock.patch.object(driver.PROBE, "install_files") as staging:
        refused(lambda: driver.install(SimpleNamespace(archive=b, archive_sha256=sha_b), state), "occupied immutable history destination must refuse", errors=(FileExistsError,))
        require(not staging.called and tree_bytes(state) == before, "history reservation failure must occur before staging writes")
    reserved.rmdir()
    conflicting = work / "install-conflict.zip"
    sha = archive(conflicting, [("42/mod.info", "id=KnoxAtlas\n"), ("42/x", "x"), ("42/x/y", "y")])
    refused(lambda: driver.install(SimpleNamespace(archive=conflicting, archive_sha256=sha), state), "file and descendant collision must refuse before install state writes")
    require(tree_bytes(state) == original, "ambiguous archive leaves native cache, manifest, and history unchanged")
    state, caches = install_state(work, driver, "rollback-after-swap", a, sha_a)
    complete_fixture(state, 1)
    original = tree_bytes(state)
    write_json = driver.PROBE.write_json
    def fail_commit(path, value):
        if path == state / "probe.json" and value["archive_sha256"] == sha_b:
            for role in caches:
                def enter():
                    with driver.PROBE.launch_lease(state, role):
                        raise AssertionError("launch entered before install commit or rollback")
                refused(enter, "install must retain every role lease after replacement", errors=(BlockingIOError,))
            raise OSError("independent injected post-swap manifest failure")
        return write_json(path, value)
    with mock.patch.object(driver.PROBE, "write_json", side_effect=fail_commit):
        refused(lambda: driver.install(SimpleNamespace(archive=b, archive_sha256=sha_b), state), "post-swap commit failure must roll back", errors=(OSError,))
    require(tree_bytes(state) == original and all(not list((cache / "mods").glob("KnoxAtlas.*")) for cache in caches.values()), "post-swap rollback restores exact original bytes and removes all transaction artifacts")


def check_leases(work, probe):
    state = work / "lease"
    state.mkdir()
    cache = state / "client"
    cache.mkdir()
    manifest = {"schema_version": 1, "state": str(state), "caches": {"client": str(cache)}, "processes": {}}
    probe.write_json(state / "probe.json", manifest)
    with mock.patch.object(probe, "active_cache", return_value=False), mock.patch.object(probe, "owned_process", return_value=True):
        with probe.launch_lease(state, "client"):
            def second():
                with probe.launch_lease(state, "client"):
                    raise AssertionError("second admission entered an occupied cache lease")
            refused(second, "second cache launch must refuse atomically", errors=(BlockingIOError,))
        with probe.launch_lease(state, "client"):
            pass
        flock = probe.fcntl.flock
        def claim_after_acquire(descriptor, operation):
            flock(descriptor, operation)
            probe.write_json(state / "probe.json", dict(manifest, processes={"client": {"role": "client", "independentOwner": "other invocation"}}))
        with mock.patch.object(probe.fcntl, "flock", side_effect=claim_after_acquire):
            def stale():
                with probe.launch_lease(state, "client"):
                    raise AssertionError("stale pre-lock manifest admitted a second owner")
            refused(stale, "admission must reread the manifest under its cache lease")
    probe.write_json(state / "probe.json", manifest)
    with mock.patch.object(probe, "active_cache", return_value=True):
        def active():
            with probe.launch_lease(state, "client"):
                raise AssertionError("active unrecorded cache admitted another launch")
        refused(active, "an active cache must refuse even without a current process record")


def check_clocks(driver):
    launch = {"cleanup_epoch": 10, "cleanup_monotonic": 30}
    for epoch, monotonic, expected in ((9, 20, 1), (0, 29.75, 0.25), (10, 20, 0), (0, 31, 0)):
        with mock.patch.object(driver.time, "time", return_value=epoch), mock.patch.object(driver.time, "monotonic", return_value=monotonic):
            require(driver.cleanup_remaining(launch) == expected, "every cleanup wait must consume the minimum remaining original clock budget")
    tree = ast.parse((ROOT / "tests/live/driver.py").read_text())
    owner = next(node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name == "launch_owned")
    cleanup = next(node for node in owner.body if isinstance(node, ast.FunctionDef) and node.name == "cleanup")
    waits = [node for node in ast.walk(cleanup) if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr == "wait"]
    require(len(waits) == 2 and all(any(keyword.arg == "timeout" and isinstance(keyword.value, ast.Call) and isinstance(keyword.value.func, ast.Name) and keyword.value.func.id == "remaining" for keyword in node.keywords) for node in waits), "terminate and kill waits must both use the same cleanup budget")
    guard = next(node for node in owner.body if isinstance(node, ast.Try))
    final = ast.unparse(ast.Module(body=guard.finalbody, type_ignores=[]))
    require('cleanup(process, \'game\', verify_game)' in final and 'cleanup(xvfb, \'xvfb\', verify_display)' in final and "result.json" in final, "owner attempts independent cleanup and result publication through its finally block")
    source = (ROOT / "tests/live/driver.py").read_text()
    require("signal.SIGTERM, signal.SIGHUP, signal.SIGINT" in source and '"cancelled_signal"' in source, "owner installs all three cancellation signals and records their failed outcome")


def check_install_admission(work, driver):
    probe = driver.PROBE
    a, b = work / "lease-a.zip", work / "lease-b.zip"
    sha_a = archive(a, [("42/mod.info", "id=KnoxAtlas\nname=A\n")])
    sha_b = archive(b, [("42/mod.info", "id=KnoxAtlas\nname=B\n")])
    state, caches = install_state(work, driver, "install-admission", a, sha_a)
    complete_fixture(state, 1)
    args = SimpleNamespace(archive=b, archive_sha256=sha_b)
    before = tree_bytes(state)
    for role in caches:
        with probe.launch_lease(state, role):
            refused(lambda: driver.install(args, state), "install must refuse every occupied affected cache lease", errors=(BlockingIOError,))
            require(tree_bytes(state) == before, "refused install preserves exact native, manifest, and evidence bytes")
        for released in caches:
            with probe.launch_lease(state, released):
                pass
    install_files = probe.install_files
    def while_installing(files, target):
        for role in caches:
            def enter():
                with probe.launch_lease(state, role):
                    raise AssertionError("launch entered during archive staging")
            refused(enter, "install must retain every cache lease through staging", errors=(BlockingIOError,))
        install_files(files, target)
    with mock.patch.object(probe, "install_files", side_effect=while_installing):
        result = driver.install(args, state)
    snapshot = Path(result["previous_evidence"])
    require((snapshot / "probe.json").read_bytes() == before["probe.json"], "admitted install preserves the exact original manifest snapshot")
    require(all((cache / "mods/KnoxAtlas/42/mod.info").read_text() == "id=KnoxAtlas\nname=B\n" for cache in caches.values()), "admitted install updates every affected cache")
    complete_fixture(state, 2)
    current = json.loads((state / "probe.json").read_text())
    flock = probe.fcntl.flock
    calls = []
    def change_roles(descriptor, operation):
        flock(descriptor, operation)
        calls.append(descriptor)
        if len(calls) == len(caches):
            changed = json.loads((state / "probe.json").read_text())
            del changed["installed_files"]["server"]
            probe.write_json(state / "probe.json", changed)
    with mock.patch.object(probe.fcntl, "flock", side_effect=change_roles), mock.patch.object(probe, "install_files") as staging:
        refused(lambda: driver.install(args, state), "install must reread affected roles after acquiring every lease")
        require(not staging.called, "changed ownership refuses before staging any archive bytes")
    probe.write_json(state / "probe.json", current)


def filesystem_state(root):
    return {str(path.relative_to(root)): (stat.S_IMODE(path.lstat().st_mode), path.read_bytes() if path.is_file() else None)
            for path in root.rglob("*")}


def check_clone_and_jvm_boundaries(work, probe):
    game = work / "unexecuted-runtime"
    (game / "jre64/bin").mkdir(parents=True)
    (game / "jre64/bin/java").write_bytes(b"boundary fixture never executed")
    (game / "projectzomboid.jar").write_bytes(b"boundary fixture never executed")
    package = work / "clone.zip"
    sha = archive(package, [("42/mod.info", "id=KnoxAtlas\n")])
    source_state = work / "clone-owner"
    source_state.mkdir()
    clone = source_state / "client"
    clone.mkdir()
    (clone / "native-saved-byte").write_bytes(b"independent saved native cache")
    (clone / ".knoxatlas-launch.lock").touch()
    binding = {"state": str(source_state), "cache": str(clone), "role": "client"}
    probe.write_json(clone / ".knoxatlas-owner.json", binding)
    probe.write_json(source_state / "probe.json", {"state": str(source_state), "schema_version": 1, "caches": {"client": str(clone)}, "processes": {}})
    def arguments(state):
        return SimpleNamespace(game=game, archive=package, archive_sha256=sha, subject="atlas", observer=False,
                               server_opt_in=False, cache=state / "client", server_cache=state / "server",
                               evidence=state / "proof", clone_cache=clone, port=0, udp_port=0)
    for field in ("state", "cache", "server_cache", "evidence"):
        for relation, value in (("equal", clone), ("ancestor", source_state), ("descendant", clone / "nested-destination")):
            state = work / ("overlap-" + field + "-" + relation)
            args = arguments(state)
            if field == "state":
                state = value
                args = arguments(state)
            else:
                setattr(args, field, value)
            before = filesystem_state(work)
            refused(lambda: probe.stage(args, state), "clone must reject source equality and ancestry with every destination")
            require(filesystem_state(work) == before, "clone overlap refusal precedes the first destination mutation")
    state = work / "blocked-clone"
    args = arguments(state)
    before = filesystem_state(work)
    with probe.launch_lease(source_state, "client"):
        refused(lambda: probe.stage(args, state), "clone must refuse an occupied source lease", errors=(BlockingIOError,))
    require(filesystem_state(work) == before, "occupied clone lease refuses before destination writes")
    flock = probe.fcntl.flock
    def change_binding(descriptor, operation):
        flock(descriptor, operation)
        probe.write_json(clone / ".knoxatlas-owner.json", dict(binding, role="server"))
    with mock.patch.object(probe.fcntl, "flock", side_effect=change_binding):
        refused(lambda: probe.stage(args, state), "clone must reread its source ownership under the lease")
    require(not state.exists(), "changed clone ownership refuses before state creation")
    probe.write_json(clone / ".knoxatlas-owner.json", binding)
    original_copy = probe.shutil.copytree
    copying = []
    def copy_under_lease(source, target, *args, **kwargs):
        if Path(source) == clone:
            def enter():
                with probe.launch_lease(source_state, "client"):
                    raise AssertionError("source launch entered during clone copy")
            refused(enter, "source lease must cover the actual recursive copy", errors=(BlockingIOError,))
            copying.append(True)
        return original_copy(source, target, *args, **kwargs)
    state = work / "accepted-clone"
    with mock.patch.object(probe, "free_port", side_effect=[41000, 41001]), mock.patch.object(probe.shutil, "copytree", side_effect=copy_under_lease):
        manifest = probe.stage(arguments(state), state)
    require(copying == [True] and (state / "client/native-saved-byte").read_bytes() == b"independent saved native cache", "disjoint stopped clone copies independent saved bytes while admitted")
    with probe.launch_lease(source_state, "client"):
        pass
    all_paths = []
    for role in ("client", "server"):
        paths = [state / (role + "-home"), state / (role + "-tmp")]
        all_paths.extend(paths)
        require(all(path.is_dir() and path.stat().st_uid == os.getuid() and stat.S_IMODE(path.stat().st_mode) == 0o700 for path in paths), "stage creates owned private per-role JVM directories")
        args = SimpleNamespace(command="launch-" + role, dry_run=True)
        command = probe.launch(args, state, manifest)["argv"]
        for property_name, path in zip(("user.home", "java.io.tmpdir"), paths):
            value = "-D" + property_name + "=" + str(path)
            require(command.count(value) == 1 and command.index(value) < command.index(probe.MAIN[role]), "native command explicitly sets each private JVM property before the entry point")
        paths[0].chmod(0o755)
        refused(lambda: probe.launch(args, state, manifest), "launch refuses an exposed JVM home")
        require(stat.S_IMODE(paths[0].stat().st_mode) == 0o755, "launch validates existing directories without silently repairing them")
        paths[0].chmod(0o700)
        paths[1].rmdir()
        refused(lambda: probe.launch(args, state, manifest), "launch refuses a missing JVM temporary directory")
        require(not paths[1].exists(), "launch does not fabricate missing staged JVM directories")
        paths[1].mkdir(mode=0o700)
        with mock.patch.object(probe.os, "getuid", return_value=os.getuid() + 1):
            refused(lambda: probe.launch(args, state, manifest), "launch refuses JVM directories owned by another user")
        paths[1].rmdir()
        paths[1].symlink_to(paths[0], target_is_directory=True)
        refused(lambda: probe.launch(args, state, manifest), "launch refuses a linked JVM temporary directory")
        paths[1].unlink()
        paths[1].mkdir(mode=0o700)
    require(len(set(all_paths)) == 4, "client and server JVM home and temporary directories remain separate")


def main():
    driver = module("boundary_driver", ROOT / "tests/live/driver.py")
    reader = module("boundary_reader", ROOT / "tests/live/readback.py")
    probe = driver.PROBE
    def forbidden(*args, **kwargs):
        raise AssertionError("pure boundary checks must never observe or launch a process")
    patches = [mock.patch.object(probe, name, side_effect=forbidden) for name in ("active_cache", "owned_process", "process_identity")]
    patches += [mock.patch.object(probe.subprocess, name, side_effect=forbidden) for name in ("Popen", "run")]
    for patch in patches:
        patch.start()
    try:
        parent = Path.home() / ".local/state/app-verification/KnoxAtlas"
        with tempfile.TemporaryDirectory(prefix="pure-harness-boundaries-", dir=parent) as directory:
            work = Path(directory)
            check_archives(work, probe)
            check_envelopes(work, reader)
            with mock.patch.object(probe, "active_cache", return_value=False):
                check_installs(work, driver)
                check_install_admission(work, driver)
                check_clone_and_jvm_boundaries(work, probe)
            check_leases(work, probe)
            check_clocks(driver)
    finally:
        for patch in reversed(patches):
            patch.stop()
    print("PASS: pure archive limits and ambiguity, native private envelopes, repeated immutable install history and rollback, install and clone cache admission, clone destination isolation, explicit private per-role JVM properties and directory guards, original cleanup clocks, and cancellation source guards. No external command or process observation ran.")


if __name__ == "__main__":
    main()
