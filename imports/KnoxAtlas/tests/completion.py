#!/usr/bin/env python3
import copy
from datetime import datetime, timedelta, timezone
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[1]


class CompletionContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.shared = tempfile.TemporaryDirectory(prefix="atlas-completion-package-")
        cls.package = Path(cls.shared.name) / "parser-fixture.zip"
        with zipfile.ZipFile(cls.package, "w") as archive:
            for path in sorted((ROOT / "Contents").rglob("*")):
                if path.is_file():
                    archive.write(path, "KnoxAtlas/" + path.relative_to(ROOT).as_posix())
            for name in ("workshop.txt", "preview.png"):
                archive.write(ROOT / name, "KnoxAtlas/" + name)
        cls.package_hash = hashlib.sha256(cls.package.read_bytes()).hexdigest()
        cls.contract = json.loads((ROOT / "tests/acceptance/requirements-contract.json").read_text())
        spec = importlib.util.spec_from_file_location("completion_contract", ROOT / "tools/completion.py")
        cls.completion = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.completion)

    @classmethod
    def tearDownClass(cls):
        cls.shared.cleanup()

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="atlas-completion-")
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        self.register = self.directory / "coverage.json"
        self.coverage = json.loads((ROOT / "tests/acceptance/coverage.json").read_text())
        for group in ("requirements", "settings"):
            for key in self.coverage[group]:
                self.coverage[group][key] = {"state": "unverified", "contexts": {}, "evidence": []}
        self.write_register()
        result = self.run_command("--output", str(self.directory / "initial.json"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.fingerprint = json.loads((self.directory / "initial.json").read_text())["runtimeFingerprint"]

    def write_register(self):
        self.register.write_text(json.dumps(self.coverage))

    def run_command(self, *arguments):
        return subprocess.run([sys.executable, str(ROOT / "tools/completion.py"),
                               "--register", str(self.register), "--evidence-root", str(self.directory),
                               "--package", str(self.package), *arguments],
                              cwd=ROOT, text=True, capture_output=True, timeout=20)

    def proof(self, identifier="REL-05", assertion=None, lane="domain", state="verified", group="requirements"):
        profile = self.contract["lanes"][lane]
        assertion = assertion or {"name": "Parser boundary fixture, no gameplay claim", "expected": True,
                                  "actual": True, "passed": True, "scenario": "T20", "tags": [],
                                  "expectedSource": "PRD.md section 17 honest completion reporting"}
        index = len(self.coverage[group][identifier]["evidence"])
        observation = self.directory / (identifier + "-" + str(index) + "-observations.json")
        observation.write_text(json.dumps({"fixture": "receipt parser boundary only", "actual": assertion["actual"]}))
        assertion.setdefault("evidence", [observation.name])
        assertion.setdefault("actualReference", {"path": observation.name, "pointer": "/actual"})
        receipt = {"schema": 1, "runtimeFingerprint": self.fingerprint, "packageSha256": self.package_hash,
                   "context": profile["context"], "environment": {
                       "build": "42.22.2 Stable" if lane in {"native", "sp", "dedicated", "hosted"} else "parser fixture",
                       "platform": "parser fixture", "modFingerprint": hashlib.sha256(b"parser fixture").hexdigest(),
                       "engineJarSha256": hashlib.sha256(b"engine parser fixture").hexdigest(),
                       "tags": profile["tags"]},
                   "sourceHashes": dict(self.contract["sources"]),
                   "recordedAt": (datetime.now(timezone.utc) - timedelta(seconds=1)).isoformat(),
                   "durationSeconds": 0, "resources": {"fixtureBytes": observation.stat().st_size},
                   "artifacts": [{"path": observation.name, "sha256": hashlib.sha256(observation.read_bytes()).hexdigest()}],
                   group: {identifier: {"status": "pass", "assertions": [assertion]}}}
        if profile["context"] in {"sp", "mp"}:
            receipt["durationSeconds"] = 1
            execution_path = self.directory / (identifier + "-" + str(index) + "-execution.json")
            receipt["execution"] = {key: {"path": execution_path.name, "pointer": "/" + key}
                                    for key in ["context", "build", "platform", "modFingerprint", "engineJarSha256", "packageSha256", "durationSeconds", "tags"]}
            self.refresh_execution(receipt)
        path = self.directory / (identifier + "-" + str(index) + ".json")
        self.save_receipt(path, receipt)
        self.coverage[group][identifier]["state"] = state
        self.coverage[group][identifier]["contexts"][profile["context"]] = "Explicit parser fixture context."
        self.coverage[group][identifier]["evidence"].append({"path": path.name, "sha256": hashlib.sha256(path.read_bytes()).hexdigest()})
        self.write_register()
        return path, receipt

    def refresh_execution(self, receipt):
        name = receipt["execution"]["context"]["path"]
        observed = {**receipt["environment"], "context": receipt["context"],
                    "packageSha256": receipt["packageSha256"], "durationSeconds": receipt["durationSeconds"]}
        artifact = self.directory / name
        artifact.write_text(json.dumps(observed))
        receipt["artifacts"] = [item for item in receipt["artifacts"] if item["path"] != name]
        receipt["artifacts"].append({"path": name, "sha256": hashlib.sha256(artifact.read_bytes()).hexdigest()})

    def performance(self, receipt, identifier="SYS-05"):
        names = self.contract["evidencePolicy"]["performanceMetrics"]
        observed = self.directory / (identifier + "-" + receipt["context"] + "-performance.json")
        budget = self.directory / "independent-budget.json"
        observed.write_text(json.dumps({"baseline": dict.fromkeys(names, 0), "actual": dict.fromkeys(names, 1), "samples": 100}))
        budget.write_text(json.dumps({"maximum": dict.fromkeys(names, 2)}))
        for artifact in (observed, budget):
            receipt["artifacts"].append({"path": artifact.name, "sha256": hashlib.sha256(artifact.read_bytes()).hexdigest()})
        receipt["requirements"][identifier]["assertions"][0]["measurements"] = {
            name: {"unit": unit,
                   "baseline": {"path": observed.name, "pointer": "/baseline/" + name},
                   "actual": {"path": observed.name, "pointer": "/actual/" + name},
                   "maximum": {"path": budget.name, "pointer": "/maximum/" + name},
                   "samples": {"path": observed.name, "pointer": "/samples"}}
            for name, unit in names.items()}

    def performance_proofs(self):
        paths = []
        for check in self.contract["requirements"]["SYS-05"]["checks"]:
            for lane in check["lanes"]:
                path, receipt = self.proof(identifier="SYS-05", lane=lane, assertion={
                    "name": "Typed budget parser fixture", "expected": True, "actual": True, "passed": True,
                    "scenario": "T19", "tags": check["tags"], "expectedSource": "PRD.md section 15 budgets"})
                self.performance(receipt)
                self.save_receipt(path, receipt)
                paths.append((path, receipt))
        return paths

    def save_receipt(self, path, receipt):
        path.write_text(json.dumps(receipt))
        for group in ("requirements", "settings"):
            for row in self.coverage[group].values():
                for proof in row["evidence"]:
                    if proof["path"] == path.name:
                        proof["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
        self.write_register()

    def report(self):
        path = self.directory / "report.json"
        result = self.run_command("--output", str(path), "--release")
        self.assertEqual(result.returncode, 1, result.stderr)
        return json.loads(path.read_text())

    def test_open_requirements_cannot_be_a_release(self):
        report = self.report()
        self.assertFalse(report["complete"])
        self.assertEqual(report["counts"]["requirements"]["unverified"], 114)
        self.assertEqual(report["counts"]["settings"]["unverified"], 118)
        self.assertIn("hosted-client", {row["id"] for row in report["missingReleaseEnvironments"]})
        self.assertIn("prerelease-smoke", {row["id"] for row in report["missingReleaseEnvironments"]})

    def test_missing_two_letter_requirement_is_detected(self):
        del self.coverage["requirements"]["UX-01"]
        self.write_register()
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("UX-01", result.stderr)

    def test_unregistered_setting_is_detected(self):
        self.coverage["settings"]["controls.imaginary"] = copy.deepcopy(self.coverage["settings"]["controls.open"])
        self.write_register()
        self.assertEqual(self.run_command().returncode, 2)

    def test_missing_equipment_is_blocked_not_passed(self):
        self.coverage["requirements"]["UX-05"].update(state="blocked", reason="No usable controller in this fixture")
        self.write_register()
        counts = self.report()["counts"]["requirements"]
        self.assertEqual(counts["blocked"], 1)
        self.assertEqual(counts["verified"], 0)

    def test_verified_without_observations_is_rejected(self):
        self.coverage["requirements"]["DEP-01"]["state"] = "verified"
        self.write_register()
        self.assertEqual(self.run_command().returncode, 2)

    def test_justified_domain_reporting_check_does_not_close_live_conditions(self):
        self.proof()
        report = self.report()
        self.assertEqual(report["counts"]["requirements"]["verified"], 1)
        self.assertEqual(report["details"]["requirements"]["REL-05"]["missingChecks"], [])
        self.assertTrue(report["details"]["requirements"]["DEP-01"]["missingChecks"])

    def test_domain_only_pass_cannot_verify_activation(self):
        self.proof(identifier="DEP-01")
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("fixed PRD evidence", result.stderr)
        self.assertIn("DEP-01", result.stderr)

    def test_passing_domain_evidence_is_useful_partial_information(self):
        self.proof(identifier="DEP-01", state="unverified")
        detail = self.report()["details"]["requirements"]["DEP-01"]
        self.assertEqual(detail["assessment"], "partial")
        self.assertEqual(detail["acceptedEvidence"][0]["context"], "domain")
        self.assertEqual(detail["satisfiedChecks"], 0)
        self.assertTrue(any(item["lane"] == "dedicated" for item in detail["missingChecks"]))

    def test_false_observation_cannot_be_hidden_by_pass_status(self):
        self.proof(assertion={"name": "Independent expected value", "expected": 1, "actual": 2, "passed": True})
        self.assertEqual(self.run_command().returncode, 2)

    def test_boolean_is_not_a_numeric_observation(self):
        self.proof(assertion={"name": "Unknown must not become zero", "expected": False, "actual": 0, "passed": True})
        self.assertEqual(self.run_command().returncode, 2)

    def test_changed_receipt_is_rejected(self):
        path, receipt = self.proof()
        path.write_text(json.dumps(receipt) + " ")
        self.assertEqual(self.run_command().returncode, 2)

    def test_changed_underlying_observations_are_rejected(self):
        _, receipt = self.proof()
        (self.directory / receipt["artifacts"][0]["path"]).write_text("changed")
        self.assertEqual(self.run_command().returncode, 2)

    def test_old_runtime_is_rejected_even_with_matching_receipt_hash(self):
        path, receipt = self.proof()
        receipt["runtimeFingerprint"] = "0" * 64
        self.save_receipt(path, receipt)
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("different runtime", result.stderr)

    def test_expired_receipt_is_rejected(self):
        path, receipt = self.proof()
        receipt["expiresAt"] = "2000-01-01T00:00:00+00:00"
        self.save_receipt(path, receipt)
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("expired", result.stderr)

    def test_different_package_is_rejected(self):
        path, receipt = self.proof()
        receipt["packageSha256"] = "0" * 64
        self.save_receipt(path, receipt)
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("different package", result.stderr)

    def test_changed_verification_source_keeps_evidence_partial(self):
        path, receipt = self.proof(state="unverified")
        receipt["sourceHashes"]["tools/completion.py"] = "0" * 64
        self.save_receipt(path, receipt)
        detail = self.report()["details"]["requirements"]["REL-05"]
        self.assertEqual(detail["assessment"], "partial")
        self.assertEqual(detail["satisfiedChecks"], 0)
        self.assertIn("Verification source changed: tools/completion.py", detail["acceptedEvidence"][0]["qualificationGaps"])

    def test_generic_assertion_without_scenario_cannot_verify(self):
        self.proof(assertion={"name": "Generic passing assertion", "expected": True, "actual": True, "passed": True})
        self.assertEqual(self.run_command().returncode, 2)

    def test_missing_controller_input_cannot_verify_reordering(self):
        for check in self.contract["requirements"]["NAV-07"]["checks"]:
            for lane in check["lanes"]:
                self.proof(identifier="NAV-07", lane=lane, assertion={
                    "name": "Receipt contract input fixture", "expected": True, "actual": True, "passed": True,
                    "scenario": check["scenario"], "tags": [tag for tag in check["tags"] if tag != "input:controller"],
                    "expectedSource": "PRD.md section 18 T09 drag, keyboard, and controller"})
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("input:controller", result.stderr)

    def test_hosted_receipts_cannot_substitute_for_dedicated_clients(self):
        for check in self.contract["requirements"]["DEP-01"]["checks"]:
            for lane in check["lanes"]:
                if lane == "dedicated":
                    continue
                self.proof(identifier="DEP-01", lane=lane, assertion={
                    "name": "Context parser fixture", "expected": True, "actual": True, "passed": True,
                    "scenario": check["scenario"], "tags": check["tags"],
                    "expectedSource": "PRD.md section 17 separate hosted and dedicated clients"})
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("dedicated", result.stderr)

    def test_stable_tags_do_not_replace_actual_build_identity(self):
        for check in self.contract["requirements"]["NAV-07"]["checks"]:
            for lane in check["lanes"]:
                path, receipt = self.proof(identifier="NAV-07", lane=lane, assertion={
                    "name": "Build parser fixture", "expected": True, "actual": True, "passed": True,
                    "scenario": check["scenario"], "tags": check["tags"],
                    "expectedSource": "docs/approved-scope.md stable build target"})
                receipt["environment"]["build"] = "42.21"
                self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_native_files_without_restart_do_not_verify_saved_library(self):
        for check in self.contract["requirements"]["NAV-20"]["checks"]:
            for lane in check["lanes"]:
                self.proof(identifier="NAV-20", lane=lane, assertion={
                    "name": "Lifecycle parser fixture", "expected": True, "actual": True, "passed": True,
                    "scenario": check["scenario"], "tags": [tag for tag in check["tags"] if tag != "lifecycle:crash-restart"],
                    "expectedSource": "PRD.md section 18 T22 crash and restart"})
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("lifecycle:crash-restart", result.stderr)

    def test_bound_package_must_contain_current_runtime(self):
        package = self.directory / "foreign.zip"
        with zipfile.ZipFile(self.package) as original, zipfile.ZipFile(package, "w") as changed:
            for index, name in enumerate(original.namelist()):
                changed.writestr(name, b"foreign runtime" if index == 0 else original.read(name))
        result = self.run_command("--package", str(package))
        self.assertEqual(result.returncode, 2)
        self.assertIn("different runtime", result.stderr)

    def test_bound_package_rejects_stale_workshop_metadata(self):
        for filename in ("workshop.txt", "preview.png"):
            for missing in (False, True):
                with self.subTest(filename=filename, missing=missing):
                    package = self.directory / "wrong-workshop.zip"
                    with zipfile.ZipFile(self.package) as original, zipfile.ZipFile(package, "w") as changed:
                        for name in original.namelist():
                            if name == "KnoxAtlas/" + filename:
                                if not missing:
                                    changed.writestr(name, b"stale")
                            else:
                                changed.writestr(name, original.read(name))
                    result = self.run_command("--package", str(package))
                    self.assertEqual(result.returncode, 2, result.stderr)
                    self.assertIn(filename, result.stderr)

    def test_verified_evidence_needs_resource_observations(self):
        path, receipt = self.proof()
        receipt["resources"] = {"unavailable": True}
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_placeholder_counter_is_not_a_resource_measurement(self):
        path, receipt = self.proof()
        receipt["resources"] = {"unmeasured": 0}
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_explicitly_incomplete_receipt_cannot_be_promoted(self):
        path, receipt = self.proof()
        receipt["qualification"] = {"complete": False, "scope": "Domain observations only"}
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_six_setting_facets_in_domain_do_not_verify_live_settings(self):
        path, receipt = self.proof(identifier="controls.open", group="settings", state="unverified")
        receipt["settings"]["controls.open"]["assertions"] = [
            {"name": "Setting facet parser fixture", "facet": facet, "expected": True, "actual": True, "passed": True}
            for facet in ["default", "change", "invalid", "persist", "reset", "unsupported"]]
        self.save_receipt(path, receipt)
        detail = self.report()["details"]["settings"]["controls.open"]
        self.assertEqual(detail["assessment"], "partial")
        self.assertEqual(len(detail["acceptedEvidence"][0]["facets"]), 6)
        self.assertEqual(detail["satisfiedChecks"], 0)
        self.assertTrue(any("lifecycle:reconnect" in need["tags"] for need in detail["missingChecks"]))

    def test_fixed_contract_cannot_omit_a_mapped_scenario(self):
        contract = copy.deepcopy(self.contract)
        contract["requirements"]["DEP-01"]["checks"] = [
            item for item in contract["requirements"]["DEP-01"]["checks"] if item["scenario"] != "T20"]
        with self.assertRaisesRegex(ValueError, "mapped scenario"):
            self.completion.check_contract(contract, self.completion.requirements(), self.completion.settings())

    def test_empty_contract_lanes_cannot_remove_context_obligations(self):
        contract = copy.deepcopy(self.contract)
        contract["requirements"]["DEP-01"]["checks"][0]["lanes"] = []
        with self.assertRaisesRegex(ValueError, "Invalid scenario check"):
            self.completion.check_contract(contract, self.completion.requirements(), self.completion.settings())

    def test_contract_cannot_drop_a_setting_facet(self):
        contract = copy.deepcopy(self.contract)
        for check in contract["settings"]["checks"]:
            check["facets"] = [facet for facet in check["facets"] if facet != "invalid"]
        with self.assertRaisesRegex(ValueError, "misses required facets"):
            self.completion.check_contract(contract, self.completion.requirements(), self.completion.settings())

    def test_assertion_cannot_forge_dedicated_environment(self):
        assertion = {"name": "Hosted identity parser fixture", "expected": True, "actual": True, "passed": True,
                     "scenario": "T01", "tags": self.contract["lanes"]["dedicated"]["tags"],
                     "expectedSource": "PRD.md section 17 dedicated clients"}
        self.proof(identifier="DEP-01", lane="hosted", assertion=assertion)
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("cannot declare environment identity", result.stderr)

    def test_environment_cannot_claim_two_server_types(self):
        path, receipt = self.proof(identifier="DEP-01", lane="hosted")
        receipt["environment"]["tags"] = receipt["environment"]["tags"] + ["server:dedicated"]
        self.refresh_execution(receipt)
        self.save_receipt(path, receipt)
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("Contradictory environment identity", result.stderr)

    def test_assertion_cannot_relabel_stable_client_as_prerelease(self):
        _, receipt = self.proof(identifier="DEP-01", lane="sp", state="unverified", assertion={
            "name": "Build identity fixture", "expected": True, "actual": True, "passed": True,
            "scenario": "T01", "tags": ["build:pre-release", "scope:reported-build-platform"],
            "expectedSource": "PRD.md section 17 separate pre-release smoke"})
        need = next(row for row in self.contract["releaseEnvironments"] if row["id"] == "prerelease-smoke")
        assertion = receipt["requirements"]["DEP-01"]["assertions"][0]
        self.assertFalse(self.completion.observation_matches(receipt, assertion, need, self.contract))

    def test_prefix_only_oracle_does_not_qualify(self):
        path, receipt = self.proof()
        receipt["requirements"]["REL-05"]["assertions"][0]["expectedSource"] = "independent:"
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_independent_oracle_must_resolve_to_expected_value(self):
        path, receipt = self.proof()
        oracle = self.directory / "independent-oracle.json"
        oracle.write_text('{"expected":true}')
        receipt["artifacts"].append({"path": oracle.name, "sha256": hashlib.sha256(oracle.read_bytes()).hexdigest()})
        receipt["requirements"]["REL-05"]["assertions"][0]["expectedSource"] = "independent:independent-oracle.json#/expected"
        self.save_receipt(path, receipt)
        self.assertEqual(self.report()["counts"]["requirements"]["verified"], 1)
        receipt["requirements"]["REL-05"]["assertions"][0]["expectedSource"] = "independent:independent-oracle.json#/missing"
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_hashed_non_game_artifact_is_not_client_execution(self):
        path, receipt = self.proof(identifier="DEP-01", lane="sp", state="unverified")
        for reference in receipt["execution"].values():
            reference["path"] = receipt["artifacts"][0]["path"]
        self.save_receipt(path, receipt)
        accepted = self.report()["details"]["requirements"]["DEP-01"]["acceptedEvidence"][0]
        self.assertIn("Hashed actual-client execution fields matching the receipt", accepted["qualificationGaps"])

    def test_detached_actual_value_cannot_qualify(self):
        path, receipt = self.proof()
        receipt["requirements"]["REL-05"]["assertions"][0]["actualReference"]["pointer"] = "/fixture"
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_null_performance_and_unmeasured_resources_do_not_verify(self):
        for check in self.contract["requirements"]["SYS-05"]["checks"]:
            for lane in check["lanes"]:
                path, receipt = self.proof(identifier="SYS-05", lane=lane, assertion={
                    "name": "No observed result", "expected": None, "actual": None, "passed": True,
                    "scenario": "T19", "tags": check["tags"], "expectedSource": "independent:"})
                receipt["durationSeconds"] = 0
                receipt["resources"] = {"unmeasured": 0}
                self.refresh_execution(receipt)
                self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_performance_budget_uses_referenced_typed_measurements(self):
        paths = self.performance_proofs()
        self.assertEqual(self.report()["details"]["requirements"]["SYS-05"]["satisfiedChecks"], 2)
        path, receipt = paths[0]
        metric = receipt["requirements"]["SYS-05"]["assertions"][0]["measurements"]["frameP99Ms"]
        metric["unit"] = "frames"
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)
        metric["unit"] = "ms"
        metric["actual"] = metric["maximum"]
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_reference_metadata_cannot_disguise_reused_baseline(self):
        path, receipt = self.performance_proofs()[0]
        metric = receipt["requirements"]["SYS-05"]["assertions"][0]["measurements"]["frameP99Ms"]
        metric["baseline"] = {**metric["actual"], "description": "Same observation"}
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_budget_aliases_are_not_independent_artifacts(self):
        path, original = self.performance_proofs()[0]
        for kind in ["dot", "symlink", "copy", "reencoded"]:
            with self.subTest(kind=kind):
                receipt = copy.deepcopy(original)
                metric = receipt["requirements"]["SYS-05"]["assertions"][0]["measurements"]["frameP99Ms"]
                observed = self.directory / metric["actual"]["path"]
                alias = self.directory / (kind + "-budget.json")
                if kind == "symlink":
                    alias.symlink_to(observed)
                elif kind == "copy":
                    alias.write_bytes(observed.read_bytes())
                elif kind == "reencoded":
                    alias.write_text(json.dumps(json.loads(observed.read_text()), indent=4, sort_keys=True))
                name = "./" + observed.name if kind == "dot" else alias.name
                receipt["artifacts"].append({"path": name, "sha256": hashlib.sha256((self.directory / name).read_bytes()).hexdigest()})
                metric["maximum"] = {"path": name, "pointer": metric["actual"]["pointer"]}
                self.save_receipt(path, receipt)
                self.assertEqual(self.run_command().returncode, 2)

    def test_baseline_aliases_are_not_distinct_observations(self):
        path, original = self.performance_proofs()[0]
        for kind in ["dot", "copy"]:
            with self.subTest(kind=kind):
                receipt = copy.deepcopy(original)
                metric = receipt["requirements"]["SYS-05"]["assertions"][0]["measurements"]["frameP99Ms"]
                observed = self.directory / metric["actual"]["path"]
                alias = self.directory / "copied-baseline.json"
                if kind == "copy":
                    alias.write_bytes(observed.read_bytes())
                name = "./" + observed.name if kind == "dot" else alias.name
                receipt["artifacts"].append({"path": name, "sha256": hashlib.sha256(observed.read_bytes()).hexdigest()})
                metric["baseline"] = {"path": name, "pointer": metric["actual"]["pointer"]}
                self.save_receipt(path, receipt)
                self.assertEqual(self.run_command().returncode, 2)

    def test_independently_recorded_equal_numbers_remain_valid(self):
        names = self.contract["evidencePolicy"]["performanceMetrics"]
        for path, receipt in self.performance_proofs():
            measurements = receipt["requirements"]["SYS-05"]["assertions"][0]["measurements"]
            observed = self.directory / measurements["frameP99Ms"]["actual"]["path"]
            observed.write_text(json.dumps({"baseline": dict.fromkeys(names, 1), "actual": dict.fromkeys(names, 1), "samples": 100}))
            budget = self.directory / measurements["frameP99Ms"]["maximum"]["path"]
            budget.write_text(json.dumps({"maximum": dict.fromkeys(names, 1)}))
            for artifact in receipt["artifacts"]:
                artifact["sha256"] = hashlib.sha256((self.directory / artifact["path"]).read_bytes()).hexdigest()
            self.save_receipt(path, receipt)
        self.assertEqual(self.report()["details"]["requirements"]["SYS-05"]["satisfiedChecks"], 2)

    def test_malformed_json_pointer_cannot_name_an_observation(self):
        path, receipt = self.proof()
        assertion = receipt["requirements"]["REL-05"]["assertions"][0]
        observed = self.directory / assertion["actualReference"]["path"]
        observed.write_text('{"actual~x":true}')
        receipt["artifacts"][0]["sha256"] = hashlib.sha256(observed.read_bytes()).hexdigest()
        assertion["actualReference"]["pointer"] = "/actual~x"
        self.save_receipt(path, receipt)
        self.assertEqual(self.run_command().returncode, 2)

    def test_unknown_value_remains_valid_for_explicit_unknown_semantics(self):
        self.proof(identifier="QRY-04", lane="domain", state="unverified", assertion={
            "name": "Unknown stays unknown", "expected": None, "actual": None, "passed": True,
            "scenario": "T07", "tags": ["oracle:independent-fixture"],
            "expectedSource": "PRD.md section 7 unknown property semantics"})
        self.assertEqual(self.report()["details"]["requirements"]["QRY-04"]["satisfiedChecks"], 1)

    def test_every_declared_platform_needs_actual_client_evidence(self):
        self.coverage["declaredPlatforms"] = ["Linux", "Windows"]
        self.write_register()
        for platform in ["Linux", "Windows"]:
            path, receipt = self.proof(identifier="DEP-01", lane="sp", state="unverified", assertion={
                "name": "Platform parser fixture", "expected": True, "actual": True, "passed": True,
                "scenario": "T20", "tags": ["scope:tested-build-platform"],
                "expectedSource": "PRD.md section 17 supported operating systems"})
            receipt["environment"]["platform"] = platform
            self.refresh_execution(receipt)
            self.save_receipt(path, receipt)
            gaps = [row.get("platform") for row in self.report()["missingReleaseEnvironments"] if row["id"] == "supported-platforms"]
            self.assertEqual(gaps, ["Windows"] if platform == "Linux" else [])

    def test_qualified_package_inspection_does_not_qualify_a_platform(self):
        self.coverage["declaredPlatforms"] = ["Linux"]
        self.proof(identifier="REL-07", lane="package", assertion={
            "name": "Package-only parser fixture", "expected": True, "actual": True, "passed": True,
            "scenario": "T20", "tags": ["scope:declared-platform-matrix", "scope:tested-build-platform"],
            "expectedSource": "PRD.md section 19 Workshop archive"})
        report = self.report()
        self.assertEqual(report["details"]["requirements"]["REL-07"]["assessment"], "verified")
        self.assertEqual([row["platform"] for row in report["missingReleaseEnvironments"] if row["id"] == "supported-platforms"], ["Linux"])

    def test_scope_interpretation_cannot_be_attributed_to_user(self):
        contract = copy.deepcopy(self.contract)
        contract["scopeChanges"][1]["quote"] = "General live HTTPS refresh is therefore replaced by validated local snapshot-pack refresh and ordinary Steam Workshop updates."
        with self.assertRaisesRegex(ValueError, "exact approved answer"):
            self.completion.check_contract(contract, self.completion.requirements(), self.completion.settings())

    def test_approved_substitutions_are_reported_without_erasing_requirements(self):
        report = self.report()
        changes = {row["id"]: row for row in report["scopeChanges"]}
        self.assertIn("DEP-01", changes["normal-server-activation"]["appliesTo"])
        self.assertIn("SRC-08", changes["local-snapshot-refresh"]["appliesTo"])
        self.assertIn("DEP-01", report["pending"]["requirements"])
        self.assertIn("SRC-08", report["pending"]["requirements"])
        self.assertIn("42.22.2", changes["stable-build-target"]["expectation"])


if __name__ == "__main__":
    unittest.main()
