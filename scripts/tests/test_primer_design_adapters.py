import csv
import importlib
import io
import selectors
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import textwrap
import types
import unittest
from unittest import mock
import uuid

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[2]
ADAPTER = ROOT / "Sources/LungfishWorkflow/Resources/PrimerDesignAdapters/v1"
sys.path.insert(0, str(ADAPTER))

import common as adapter_common  # noqa: E402
import run as adapter_run  # noqa: E402
from common import (  # noqa: E402
    AdapterError,
    accept_pair_length,
    adapter_sha256,
    sha256_file,
    validate_request,
    validate_target_contract,
)
from olivar_adapter import (  # noqa: E402
    _build_reference,
    build_msa_projection,
    install_pair_guard,
    normalize_olivar_outputs,
)
from varvamp_adapter import (  # noqa: E402
    build_gap_projection,
    consensus_agreement,
    coverage_diagnostics,
    parse_native_warnings,
    generate_varvamp_config,
    normalize_varvamp_outputs,
)


ANALYSIS_ID = "11111111-1111-4111-8111-111111111111"
RUN_ID = "22222222-2222-4222-8222-222222222222"
RESULT_ID = "33333333-3333-4333-8333-333333333333"
INPUT_ID = "44444444-4444-4444-8444-444444444444"


def fasta(path: Path, rows=("ACGTACGT", "ACGTACGT")):
    path.write_text("".join(f">row{i}\n{seq}\n" for i, seq in enumerate(rows)), encoding="utf-8")


def base_request(root: Path, *, engine="olivar", mode="tiled", grouping="perInput"):
    input_path = root / "input.fasta"
    fasta(input_path)
    return {
        "schemaVersion": 1,
        "engine": engine,
        "engineVersion": "1.3.3" if engine == "olivar" else "1.3.2",
        "analysisID": ANALYSIS_ID,
        "runID": RUN_ID,
        "resultID": RESULT_ID,
        "mode": mode,
        "grouping": grouping,
        "inputs": [{"id": INPUT_ID, "label": "synthetic", "path": str(input_path)}],
        "outputDirectory": str(root / "output"),
        "options": {
            "nominalAmpliconLength": 200,
            "minimumAmpliconLength": 180,
            "maximumAmpliconLength": 220,
            "workers": 1,
        },
    }


class LiveDiagnosticsTests(unittest.TestCase):
    def test_retained_log_and_live_pipe_receive_output_before_worker_exit(self):
        with tempfile.TemporaryDirectory() as td:
            retained = Path(td) / "native-stdout.txt"
            script = """
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from run import _LiveLogTee
with Path(sys.argv[2]).open('w', encoding='utf-8') as log:
    stream = _LiveLogTee(log, sys.stdout)
    stream.write('first output\\n')
    sys.stdin.readline()
    stream.write('final tail')
"""
            process = subprocess.Popen([sys.executable, "-c", script, str(ADAPTER), str(retained)],
                                       stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            try:
                with selectors.DefaultSelector() as selector:
                    selector.register(process.stdout, selectors.EVENT_READ)
                    self.assertTrue(selector.select(timeout=2), "Live output must arrive before the worker exits")
                self.assertIsNone(process.poll())
                self.assertEqual(process.stdout.readline(), b"first output\n")
                self.assertEqual(retained.read_text(), "first output\n")
                stdout, stderr = process.communicate(input=b"continue\n", timeout=2)
                self.assertEqual(process.returncode, 0, stderr.decode())
                self.assertEqual(stdout, b"final tail")
                self.assertEqual(retained.read_text(), "first output\nfinal tail")
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate()


class RequestContractTests(unittest.TestCase):
    def test_contract_declares_pinned_versions_hashes_and_coordinates(self):
        contract = json.loads((ADAPTER / "contract.json").read_text(encoding="utf-8"))
        self.assertEqual(contract["schemaVersion"], 1)
        self.assertEqual(contract["adapterVersion"], "1.0.0")
        self.assertEqual(contract["coordinateConvention"], "zeroBasedHalfOpen")
        self.assertEqual(contract["engines"]["olivar"]["distributionVersion"], "1.3.3")
        self.assertEqual(contract["engines"]["varvamp"]["distributionVersion"], "1.3.2")
        self.assertEqual(
            contract["engines"]["olivar"]["sourceFiles"]["tiling_helper.py"],
            "2de15defe24df35b7d3eb1af7b83a621dcbc023d97a58d9a7ebd9403a0d31f74",
        )
        self.assertEqual(
            contract["engines"]["varvamp"]["sourceFiles"]["scripts/alignment.py"],
            "8d95252c460eb190dc6a23e7f3edabad48bd2608fc5bc888a990dff9d1e4ae6d",
        )

    def test_unsupported_engine_version_fails(self):
        with tempfile.TemporaryDirectory() as td:
            request = base_request(Path(td))
            request["engineVersion"] = "1.3.4"
            with self.assertRaisesRegex(AdapterError, "unsupported.*version") as raised:
                validate_request(request)
            self.assertEqual(raised.exception.code, "unsupported_version")

    def test_unsafe_existing_or_relative_output_fails(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            request = base_request(root)
            Path(request["outputDirectory"]).mkdir()
            with self.assertRaises(AdapterError) as raised:
                validate_request(request)
            self.assertEqual(raised.exception.code, "unsafe_output_path")

            request["outputDirectory"] = "relative/output"
            with self.assertRaises(AdapterError) as raised:
                validate_request(request)
            self.assertEqual(raised.exception.code, "unsafe_output_path")

    def test_non_finite_options_fail(self):
        with tempfile.TemporaryDirectory() as td:
            for value in (math.nan, math.inf, -math.inf):
                request = base_request(Path(td))
                request["options"]["minimumVariantFrequency"] = value
                with self.assertRaises(AdapterError) as raised:
                    validate_request(request)
                self.assertEqual(raised.exception.code, "invalid_option")

    def test_invalid_mode_and_grouping_fail(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            with self.assertRaises(AdapterError) as raised:
                validate_request(base_request(root, engine="olivar", mode="single"))
            self.assertEqual(raised.exception.code, "invalid_mode")

            with self.assertRaises(AdapterError) as raised:
                validate_request(base_request(root, engine="varvamp", mode="tiled", grouping="combined"))
            self.assertEqual(raised.exception.code, "invalid_grouping")

    def test_qpcr_requires_cumulative_threshold_and_reserves_amplicon_config(self):
        with tempfile.TemporaryDirectory() as td:
            request = base_request(Path(td), engine="varvamp", mode="qpcr")
            with self.assertRaises(AdapterError) as raised:
                validate_request(request)
            self.assertEqual(raised.exception.code, "invalid_option")

            request["options"]["cumulativeConsensusThreshold"] = 0.95
            request["options"]["configOverrides"] = {"QAMPLICON_LENGTH": [70, 200]}
            with self.assertRaises(AdapterError) as raised:
                validate_request(request)
            self.assertEqual(raised.exception.code, "invalid_option")

    def test_unknown_keys_and_boolean_integer_are_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            request = base_request(Path(td))
            request["surprise"] = True
            with self.assertRaises(AdapterError) as raised:
                validate_request(request)
            self.assertEqual(raised.exception.code, "invalid_request")

            request = base_request(Path(td))
            request["options"]["workers"] = True
            with self.assertRaises(AdapterError) as raised:
                validate_request(request)
            self.assertEqual(raised.exception.code, "invalid_option")

    def test_blast_database_prefix_accepts_components_and_rejects_alias(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            prefix = root / "synthetic-db"
            for suffix in (".nhr", ".nin", ".nsq"):
                Path(str(prefix) + suffix).write_bytes(("fixture" + suffix).encode())
            self.assertEqual(adapter_common.validate_blast_database_prefix(str(prefix), "blastDatabasePath"), str(prefix))
            self.assertEqual(
                [path.name for path in adapter_common.blast_database_components(prefix)],
                ["synthetic-db.nhr", "synthetic-db.nin", "synthetic-db.nsq"],
            )
            Path(str(prefix) + ".nal").write_text("DBLIST other-db\n", encoding="utf-8")
            with self.assertRaises(AdapterError) as raised:
                adapter_common.validate_blast_database_prefix(str(prefix), "blastDatabasePath")
            self.assertEqual(raised.exception.code, "unsupported_blast_alias")


class ProvenanceRetentionTests(unittest.TestCase):
    @staticmethod
    def fake_runtime():
        return {
            "modulePath": str(ADAPTER / "common.py"),
            "sourceVerification": [],
            "environmentPrefix": str(Path(sys.executable).resolve().parent.parent),
            "distribution": "test::olivar=1.3.3=fake",
            "condaPackageRecord": None,
        }

    def write_request(self, root: Path) -> tuple[dict, Path]:
        request = base_request(root)
        request_path = root / "request.json"
        request_path.write_text(json.dumps(request), encoding="utf-8")
        return request, request_path

    def test_adapter_forwards_both_native_streams_without_losing_retained_logs(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _, request_path = self.write_request(root)
            live_out, live_err = io.StringIO(), io.StringIO()

            def succeed(request, stage, recorder):
                recorder["runtime"] = self.fake_runtime()
                print("live output")
                print("live error", file=sys.stderr)
                self.assertEqual(live_out.getvalue(), "live output\n")
                self.assertEqual(live_err.getvalue(), "live error\n")
                self.assertEqual((stage / "logs/native-stdout.txt").read_text(), "live output\n")
                return [], recorder["runtime"], {"test": True}

            with mock.patch("olivar_adapter.run_olivar", side_effect=succeed), \
                    mock.patch("sys.stdout", live_out), mock.patch("sys.stderr", live_err):
                output = adapter_run.execute(request_path)
            self.assertEqual((output / "logs/native-stdout.txt").read_text(), "live output\n")
            self.assertEqual((output / "logs/native-stderr.txt").read_text(), "live error\n")

    def test_failure_retains_caller_owned_runtime_and_attempted_event(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _, request_path = self.write_request(root)

            def fail_after_verification(request, stage, recorder):
                recorder["runtime"] = self.fake_runtime()
                recorder["nativeEvents"].append({
                    "engine": "olivar", "kind": "inProcessAPI", "module": "olivar",
                    "function": "tiling", "arguments": {"out_path": str(stage / "native")},
                    "status": "attempted",
                })
                raise AdapterError("no_feasible_design", "synthetic failure")

            with mock.patch("olivar_adapter.run_olivar", side_effect=fail_after_verification):
                with self.assertRaises(AdapterError):
                    adapter_run.execute(request_path)
            provenance = json.loads((root / "output/provenance-v1.json").read_text(encoding="utf-8"))
            self.assertEqual(provenance["runtime"]["distribution"], "test::olivar=1.3.3=fake")
            self.assertEqual(provenance["nativeEvents"][0]["function"], "tiling")
            self.assertEqual(provenance["nativeEvents"][0]["status"], "failed")

    def test_success_has_durable_mapping_request_snapshot_and_event_arguments(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _, request_path = self.write_request(root)

            def succeed(request, stage, recorder):
                recorder["runtime"] = self.fake_runtime()
                config = stage / "config/input/varvamp-config.py"
                config.parent.mkdir(parents=True)
                config.write_text("VALUE = 1\n", encoding="utf-8")
                native = stage / "native/input"
                native.mkdir(parents=True)
                (native / "result.txt").write_text("result\n", encoding="utf-8")
                recorder["nativeEvents"].append({
                    "engine": "olivar", "kind": "inProcessAPI", "module": "olivar",
                    "function": "tiling",
                    "arguments": {"ref_path": "/external/reference.olvr", "out_path": str(native), "config": str(config)},
                    "status": "succeeded", "exitStatus": 0,
                })
                return [], recorder["runtime"], {"test": True}

            with mock.patch("olivar_adapter.run_olivar", side_effect=succeed):
                output = adapter_run.execute(request_path)
            provenance = json.loads((output / "provenance-v1.json").read_text(encoding="utf-8"))
            self.assertEqual(provenance["command"]["workingDirectory"], str(Path.cwd().resolve()))
            mapping = provenance["command"]["pathMappings"][0]
            self.assertFalse(Path(mapping["historicalPrefix"]).exists())
            self.assertEqual(Path(mapping["durablePrefix"]), output)
            replay_request = provenance["command"]["durableReplay"]["requestSnapshot"]
            self.assertTrue((output / replay_request["path"]).is_file())
            durable = provenance["nativeEvents"][0]["durableArguments"]
            self.assertEqual(durable["out_path"], {"base": "outputDirectory", "path": "native/input"})
            self.assertTrue((output / durable["config"]["path"]).is_file())

    def test_engine_resolution_warning_reaches_the_result_and_the_provenance(self):
        # The span-bound warning of either engine travels in the adapter resolution. This pins
        # the route that already carries varVAMP's own warnings, so a scheme the run keeps is
        # recorded with its warning in both files.
        warning = (
            "1 of 1 amplicon is outside the requested size range of 200 to 220 bp. scheme_1 is 198 bp. "
            "Olivar wrote it, so the scheme keeps it. Check its length against your protocol before you order primers."
        )
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            request, request_path = self.write_request(root)
            resolution = {"coverageDiagnostics": {request["inputs"][0]["id"]: {"nativeWarnings": [warning]}}}

            def succeed(request, stage, recorder):
                recorder["runtime"] = self.fake_runtime()
                return [], recorder["runtime"], resolution

            with mock.patch("olivar_adapter.run_olivar", side_effect=succeed):
                output = adapter_run.execute(request_path)
            provenance = json.loads((output / "provenance-v1.json").read_text(encoding="utf-8"))
            result = json.loads((output / "adapter-result-v1.json").read_text(encoding="utf-8"))
            self.assertEqual(provenance["settings"]["resolved"]["adapterResolution"], resolution)
            self.assertEqual(result["resolvedOptions"]["adapterResolution"], resolution)

    def test_input_mutation_fails_and_keeps_pre_execution_checksum(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            request, request_path = self.write_request(root)
            input_path = Path(request["inputs"][0]["path"])
            initial_sha = sha256_file(input_path)

            def mutate(request, stage, recorder):
                recorder["runtime"] = self.fake_runtime()
                input_path.write_text(">changed\nTTTT\n", encoding="utf-8")
                return [], recorder["runtime"], {"test": True}

            with mock.patch("olivar_adapter.run_olivar", side_effect=mutate):
                with self.assertRaises(AdapterError) as raised:
                    adapter_run.execute(request_path)
            self.assertEqual(raised.exception.code, "input_changed")
            provenance = json.loads((root / "output/provenance-v1.json").read_text(encoding="utf-8"))
            self.assertEqual(provenance["inputs"][0]["sha256"], initial_sha)
            self.assertFalse(provenance["inputIntegrity"]["unchanged"])

    def test_blast_components_are_snapshotted_before_execution_and_rechecked(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            request, request_path = self.write_request(root)
            prefix = root / "synthetic-db"
            components = []
            for suffix in (".nhr", ".nin", ".nsq"):
                component = Path(str(prefix) + suffix)
                component.write_bytes(("before" + suffix).encode())
                components.append(component)
            request["options"]["blastDatabasePath"] = str(prefix)
            request_path.write_text(json.dumps(request), encoding="utf-8")
            initial_sha = sha256_file(components[0])

            def mutate_component(request, stage, recorder):
                recorder["runtime"] = self.fake_runtime()
                components[0].write_bytes(b"after")
                return [], recorder["runtime"], {"test": True}

            with mock.patch("olivar_adapter.run_olivar", side_effect=mutate_component):
                with self.assertRaises(AdapterError) as raised:
                    adapter_run.execute(request_path)
            self.assertEqual(raised.exception.code, "input_changed")
            provenance = json.loads((root / "output/provenance-v1.json").read_text(encoding="utf-8"))
            self.assertEqual(len(provenance["auxiliaryInputs"]), 3)
            recorded = next(item for item in provenance["auxiliaryInputs"] if item["path"] == str(components[0]))
            self.assertEqual(recorded["sha256"], initial_sha)
            self.assertFalse(provenance["inputIntegrity"]["unchanged"])

    def test_added_blast_alias_after_snapshot_fails_prefix_set_integrity(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            request, request_path = self.write_request(root)
            prefix = root / "synthetic-db"
            for suffix in (".nhr", ".nin", ".nsq"):
                Path(str(prefix) + suffix).write_bytes(("before" + suffix).encode())
            request["options"]["blastDatabasePath"] = str(prefix)
            request_path.write_text(json.dumps(request), encoding="utf-8")

            def add_alias(request, stage, recorder):
                recorder["runtime"] = self.fake_runtime()
                Path(str(prefix) + ".nal").write_text("DBLIST other-db\n", encoding="utf-8")
                return [], recorder["runtime"], {"test": True}

            with mock.patch("olivar_adapter.run_olivar", side_effect=add_alias):
                with self.assertRaises(AdapterError) as raised:
                    adapter_run.execute(request_path)
            self.assertEqual(raised.exception.code, "input_changed")
            provenance = json.loads((root / "output/provenance-v1.json").read_text(encoding="utf-8"))
            prefix_check = provenance["inputIntegrity"]["blastDatabasePrefixes"][0]
            self.assertFalse(prefix_check["unchanged"])
            self.assertEqual(prefix_check["validationError"]["code"], "unsupported_blast_alias")
            self.assertIn(str(prefix) + ".nal", prefix_check["postExecutionCandidates"])

    def test_varvamp_verification_failure_retains_actual_config_environment(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            request = base_request(root, engine="varvamp", mode="single")
            request_path = root / "request.json"
            request_path.write_text(json.dumps(request), encoding="utf-8")
            with mock.patch(
                "varvamp_adapter.verify_runtime",
                side_effect=AdapterError("runtime_verification_failed", "synthetic verification failure"),
            ):
                with self.assertRaises(AdapterError):
                    adapter_run.execute(request_path)
            provenance = json.loads((root / "output/provenance-v1.json").read_text(encoding="utf-8"))
            config_path = provenance["command"]["environment"]["VARVAMP_CONFIG"]
            self.assertIn(".adapter-stage-", config_path)
            self.assertTrue(config_path.endswith("/config/" + INPUT_ID + "/varvamp-config.py"))
            verify_event = next(event for event in provenance["nativeEvents"] if event["function"] == "verify_runtime")
            self.assertEqual(verify_event["status"], "failed")

    def test_target_contract_rejects_assay_member_missing_reciprocal_assay_id(self):
        assay_one = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        assay_two = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        oligo_id = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
        target = {
            "id": INPUT_ID, "label": "target", "referencePath": "generated/reference.fasta",
            "referenceID": "reference", "referenceLength": 20, "sourceInputID": INPUT_ID,
            "bindingProjectionPath": "mappings/input.json",
            "assays": [
                {"id": assay_one, "start": 0, "end": 10, "memberIDs": [oligo_id], "pool": None, "status": "selected", "rank": 1, "nativeMetadata": {}},
                {"id": assay_two, "start": 5, "end": 15, "memberIDs": [oligo_id], "pool": None, "status": "alternative", "rank": 2, "nativeMetadata": {}},
            ],
            "oligos": [
                {"id": oligo_id, "name": "left", "role": "forward", "sequence": "ACGT", "start": 0, "end": 4,
                 "strand": "+", "assayIDs": [assay_one], "pool": None, "nativeMetadata": {}},
            ],
        }
        with self.assertRaisesRegex(AdapterError, "membership"):
            validate_target_contract(target)


class OlivarPairGuardTests(unittest.TestCase):
    def test_inclusive_pair_length_guard_and_invalid_range(self):
        self.assertTrue(accept_pair_length(200, minimum=180, maximum=220))
        self.assertFalse(accept_pair_length(179, minimum=180, maximum=220))
        self.assertFalse(accept_pair_length(221, minimum=180, maximum=220))
        with self.assertRaises(AdapterError) as raised:
            accept_pair_length(200, minimum=221, maximum=220)
        self.assertEqual(raised.exception.code, "invalid_amplicon_range")

    def test_guard_filters_before_saddle_and_fails_empty_tile(self):
        events = []

        class Rows:
            def __init__(self, rows):
                self.rows = rows

            def iterrows(self):
                return enumerate(self.rows)

        # The exact pinned candidate-construction fragment is intentional: the
        # adapter refuses to patch any unexpected upstream source.
        def optimize(all_plex_info, config):
            n_pair = []
            for plex_id, plex_info in all_plex_info.items():
                optimize = []
                plex_amp_len = []
                for i, fp in plex_info['fP_candidate'].iterrows():
                    for j, rp in plex_info['rP_candidate'].iterrows():
                        insert_len = plex_info['insert_coords'][1] - plex_info['insert_coords'][0] + 1
                        # check amplicon length
                        amp_len = fp['primer_len'] + fp['dist'] + insert_len + rp['dist'] + rp['primer_len']
                        plex_amp_len.append(amp_len)
                        optimize.append([fp, rp])
                plex_info['optimize'] = optimize
                n_pair.append(len(optimize))
            events.append("SADDLE")
            return all_plex_info, []

        module = types.ModuleType("fake_tiling_helper")
        module.optimize = optimize
        install_pair_guard(module, minimum=180, maximum=220)
        plexes = {
            "tile-1": {
                "fP_candidate": Rows([{"primer_len": 20, "dist": 0}]),
                "rP_candidate": Rows([{"primer_len": 20, "dist": 0}]),
                "insert_coords": (0, 98),  # final span 139
            }
        }
        with self.assertRaises(AdapterError) as raised:
            module.optimize(plexes, {})
        self.assertEqual(raised.exception.code, "no_feasible_design")
        self.assertEqual(events, [], "SADDLE must not run when a tile has no bounded pair")

    def test_guard_passes_only_in_range_pairs_to_saddle(self):
        # A direct candidate-list helper is exposed by the patched function's
        # observable optimize list; no downstream pair is post-filtered.
        class Rows:
            def __init__(self, rows): self.rows = rows
            def iterrows(self): return enumerate(self.rows)

        def optimize(all_plex_info, config):
            n_pair = []
            for plex_id, plex_info in all_plex_info.items():
                optimize = []
                plex_amp_len = []
                for i, fp in plex_info['fP_candidate'].iterrows():
                    for j, rp in plex_info['rP_candidate'].iterrows():
                        insert_len = plex_info['insert_coords'][1] - plex_info['insert_coords'][0] + 1
                        # check amplicon length
                        amp_len = fp['primer_len'] + fp['dist'] + insert_len + rp['dist'] + rp['primer_len']
                        plex_amp_len.append(amp_len)
                        optimize.append([fp, rp])
                plex_info['optimize'] = optimize
                n_pair.append(len(optimize))
            return [p["optimize"] for p in all_plex_info.values()], []

        module = types.ModuleType("fake_tiling_helper_pass")
        module.optimize = optimize
        install_pair_guard(module, minimum=180, maximum=220)
        plexes = {
            "tile": {
                "fP_candidate": Rows([
                    {"primer_len": 20, "dist": 0, "name": "short"},
                    {"primer_len": 30, "dist": 10, "name": "accepted"},
                ]),
                "rP_candidate": Rows([{"primer_len": 20, "dist": 0}]),
                "insert_coords": (0, 129),
            }
        }
        pair_lists, _ = module.optimize(plexes, {})
        self.assertEqual([pair[0]["name"] for pair in pair_lists[0]], ["accepted"])


class ProjectionTests(unittest.TestCase):
    def test_olivar_msa_projection_records_deleted_gap_columns(self):
        projection = build_msa_projection("AC--GT", "ACGT")
        self.assertEqual(
            projection,
            [
                {"generatedStart": 0, "generatedEnd": 2, "sourceStart": 0, "sourceEnd": 2, "kind": "mapped"},
                {"generatedStart": 2, "generatedEnd": 2, "sourceStart": 2, "sourceEnd": 4, "kind": "collapsed"},
                {"generatedStart": 2, "generatedEnd": 4, "sourceStart": 4, "sourceEnd": 6, "kind": "mapped"},
            ],
        )

    def test_varvamp_projection_distinguishes_mapped_and_collapsed_intervals(self):
        blocks = build_gap_projection(source_length=12, gaps=[[3, 4], [8, 11]], deletion_cutoff=4)
        self.assertEqual(
            blocks,
            [
                {"generatedStart": 0, "generatedEnd": 3, "sourceStart": 0, "sourceEnd": 3, "kind": "mapped"},
                {"generatedStart": 3, "generatedEnd": 4, "sourceStart": 3, "sourceEnd": 5, "kind": "collapsed"},
                {"generatedStart": 4, "generatedEnd": 7, "sourceStart": 5, "sourceEnd": 8, "kind": "mapped"},
                {"generatedStart": 7, "generatedEnd": 9, "sourceStart": 8, "sourceEnd": 12, "kind": "collapsed"},
            ],
        )


class VarVAMPCoverageDiagnosticsTests(unittest.TestCase):
    LOG = (
        "Automatic parameter selection set -t 0.99 at -a 2.\n"
        "WARNING: your amplicon lengths might be to small. Consider increasing\n"
        "\n"
        "Job:\t Creating amplicon scheme. \n"
        "Result:\t 66.62 % total coverage with 13 amplicons\n"
        "WARNING: coverage < 70 %. Possible solutions:\n"
        "\t - lower threshold\n"
        "\t - increase amplicons lengths\n"
        "\n"
        "Job:\t Trying to solve primer dimers. \n"
    )

    def test_consensus_agreement_counts_sequences_that_must_agree(self):
        # varVAMP builds a cumulative consensus: a base stays unambiguous only
        # when its count reaches threshold * N.
        self.assertEqual(consensus_agreement(0.99, 6), {"requiredAgreeing": 6, "equivalentThresholdRange": [0.84, 1.0]})
        self.assertEqual(consensus_agreement(0.8, 6), {"requiredAgreeing": 5, "equivalentThresholdRange": [0.67, 0.83]})
        # Exact multiples must not round up through floating-point error.
        self.assertEqual(consensus_agreement(0.5, 6)["requiredAgreeing"], 3)
        self.assertEqual(consensus_agreement(0.7, 10)["requiredAgreeing"], 7)
        self.assertEqual(consensus_agreement(0.99, 200), {"requiredAgreeing": 198, "equivalentThresholdRange": [0.99, 0.99]})

    def test_native_warnings_keep_each_block_with_its_suggestions(self):
        self.assertEqual(parse_native_warnings(self.LOG), [
            "your amplicon lengths might be to small. Consider increasing",
            "coverage < 70 %. Possible solutions: lower threshold; increase amplicons lengths",
        ])
        self.assertEqual(parse_native_warnings("Result: all done\n"), [])

    def test_unresolved_primer_dimers_give_a_warning_that_names_the_count_and_the_file(self):
        # varVAMP reports unresolved dimers as a progress result, not as a WARNING line (VARVAMP-UNSOLVED-DIMERS-SILENT).
        unresolved = "Job:\t Trying to solve primer dimers. \nResult:\t 5/37 dimers could not be resolved\n"
        warning = (
            "5 of 37 primer dimers could not be resolved. The two primers of each listed pair may bind each other "
            "in their pool, which can lower the yield of their amplicons. varVAMP lists the pairs in "
            "unsolvable_primer_dimers.txt, in this input's folder under native/adapter-output/native in the saved scheme. "
            "Check those pairs before you order primers."
        )
        self.assertEqual(parse_native_warnings(unresolved), [warning])
        # The warning joins the others in log order, and a log of resolved dimers stays silent.
        self.assertEqual(parse_native_warnings(self.LOG + "Result:\t 5/37 dimers could not be resolved\n")[2:], [warning])
        self.assertEqual(
            parse_native_warnings("Job:\t Trying to solve primer dimers. \nResult:\t all dimers (n=12) could be resolved\n"), [])
        # The record the adapter writes carries it too.
        diagnostics = coverage_diagnostics(
            mode="tiled", requested_threshold=None, effective_threshold=0.99,
            sequence_count=6, log_text=unresolved)
        self.assertEqual(diagnostics["nativeWarnings"], [warning])

    def test_coverage_diagnostics_records_threshold_source_and_tiling_model(self):
        diagnostics = coverage_diagnostics(
            mode="tiled", requested_threshold=None, effective_threshold=0.99,
            sequence_count=6, log_text=self.LOG)
        self.assertEqual(diagnostics, {
            "sequenceCount": 6,
            "thresholdSource": "automatic",
            "effectiveThreshold": 0.99,
            "requiredAgreeing": 6,
            "equivalentThresholdRange": [0.84, 1.0],
            "nativeWarnings": [
                "your amplicon lengths might be to small. Consider increasing",
                "coverage < 70 %. Possible solutions: lower threshold; increase amplicons lengths",
            ],
            "tilingModel": "longestContiguousChain",
        })
        requested = coverage_diagnostics(
            mode="single", requested_threshold=0.8, effective_threshold=0.8,
            sequence_count=6, log_text="")
        self.assertEqual(requested["thresholdSource"], "requested")
        self.assertNotIn("tilingModel", requested)


class VarVAMPConfigTests(unittest.TestCase):
    def test_generated_config_has_validated_literals_and_forced_qpcr_bounds(self):
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / "varvamp_config.py"
            resolved = generate_varvamp_config(
                path,
                mode="qpcr",
                minimum=80,
                maximum=160,
                overrides={"PRIMER_SIZES": [19, 25, 22], "QPROBE_DISTANCE": [5, 14]},
            )
            self.assertEqual(resolved["QAMPLICON_LENGTH"], [80, 160])
            namespace = {}
            exec(path.read_text(encoding="utf-8"), {"__builtins__": {}}, namespace)
            self.assertEqual(namespace["QAMPLICON_LENGTH"], (80, 160))
            self.assertEqual(namespace["PRIMER_SIZES"], (19, 25, 22))

    def test_config_rejects_unknown_or_code_shaped_values(self):
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / "varvamp_config.py"
            for overrides in (
                {"UNKNOWN": 1},
                {"PRIMER_HAIRPIN": "__import__('os').system('false')"},
                {"PRIMER_SIZES": [18, 24]},
            ):
                with self.assertRaises(AdapterError):
                    generate_varvamp_config(path, mode="tiled", minimum=180, maximum=220, overrides=overrides)


class NativeNormalizationTests(unittest.TestCase):
    def test_olivar_preprocess_uses_unique_reference_title_for_same_named_msas(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            observed_names = []

            def run_preprocess(msa_path, msa_filename, prefix, n_cpu, min_var, deg):
                observed_names.append(msa_filename)
                fasta_path = Path(prefix) / f"{msa_filename}_consensus.fasta"
                variant_path = Path(prefix) / f"{msa_filename}_var.csv"
                fasta_path.write_text(f">{msa_filename}\n" + "A" * 500 + "\n", encoding="utf-8")
                variant_path.write_text("position,reference,alternative,frequency\n", encoding="utf-8")
                return str(fasta_path), str(variant_path)

            fake_main = types.SimpleNamespace(
                __file__=__file__,
                run_preprocess=run_preprocess,
                run_build=lambda *args, **kwargs: None,
            )
            recorder = {"nativeEvents": []}
            for directory, title in (("first", "input-one"), ("second", "input-two")):
                msa_path = root / directory / "primary.aligned.fasta"
                msa_path.parent.mkdir()
                fasta(msa_path, ("A" * 500, "A" * 500))
                out_path = root / f"out-{directory}"
                out_path.mkdir()
                _build_reference(
                    {"main": fake_main},
                    msa_path=msa_path,
                    out_path=out_path,
                    title=title,
                    workers=1,
                    minimum_variant_frequency=0.01,
                    degenerate=False,
                    blast_database=None,
                    recorder=recorder,
                )

            self.assertEqual(observed_names, ["input-one", "input-two"])
            preprocess_events = [event for event in recorder["nativeEvents"] if event["function"] == "run_preprocess"]
            self.assertEqual(
                [event["arguments"]["msa_filename"] for event in preprocess_events],
                ["input-one", "input-two"],
            )

    def test_olivar_csv_bed_coordinate_agreement_and_membership(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "scheme_ref.fasta").write_text(">ref\n" + "A" * 250 + "\n", encoding="utf-8")
            with (root / "scheme.csv").open("w", newline="", encoding="utf-8") as handle:
                writer = csv.DictWriter(handle, fieldnames=[
                    "reference", "amplicon_id", "pool", "fP", "rP", "start",
                    "insert_start", "insert_end", "end", "amplicon", "insert", "fP_full", "rP_full",
                ])
                writer.writeheader()
                writer.writerow({
                    "reference": "scheme", "amplicon_id": "scheme_1", "pool": "1",
                    "fP": "ACGTR", "rP": "TGCAY", "start": "11", "insert_start": "16",
                    "insert_end": "204", "end": "208", "amplicon": "A" * 198,
                    "insert": "A" * 189, "fP_full": "ACGTR", "rP_full": "TGCAY",
                })
            (root / "scheme.primer.bed").write_text(
                "scheme\t10\t15\tscheme_1_LEFT_1\t1\t+\tACGTR\n"
                "scheme\t204\t208\tscheme_1_RIGHT_1\t1\t-\tTGCAY\n",
                encoding="utf-8",
            )
            target, warnings = normalize_olivar_outputs(
                root, title="scheme", source_input_id=INPUT_ID, target_id=str(uuid.uuid4()),
                label="synthetic", reference_path="native/input/scheme_ref.fasta", minimum=180, maximum=220,
            )
            self.assertEqual(warnings, [])
            self.assertEqual((target["assays"][0]["start"], target["assays"][0]["end"]), (10, 208))
            self.assertEqual(set(target["assays"][0]["memberIDs"]), {o["id"] for o in target["oligos"]})
            self.assertEqual([o["role"] for o in target["oligos"]], ["forward", "reverse"])
            self.assertEqual([o["strand"] for o in target["oligos"]], ["+", "-"])

            (root / "scheme.primer.bed").write_text(
                "scheme\t9\t15\tscheme_1_LEFT_1\t1\t+\tACGTR\n"
                "scheme\t204\t208\tscheme_1_RIGHT_1\t1\t-\tTGCAY\n",
                encoding="utf-8",
            )
            with self.assertRaises(AdapterError) as raised:
                normalize_olivar_outputs(
                    root, title="scheme", source_input_id=INPUT_ID, target_id=str(uuid.uuid4()),
                    label="synthetic", reference_path="native/input/scheme_ref.fasta", minimum=180, maximum=220,
                )
            self.assertEqual(raised.exception.code, "native_contract_mismatch")

    def test_varvamp_qpcr_preserves_reverse_probe_and_alternative_assays(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "ambiguous_consensus.fasta").write_text(">vv_ambiguous_consensus\n" + "ACGT" * 60 + "\n", encoding="utf-8")
            (root / "amplicons.bed").write_text(
                "vv_ambiguous_consensus\t10\t100\tvv_0\t1\t.\n"
                "vv_ambiguous_consensus\t110\t200\tvv_1\t2\t.\n",
                encoding="utf-8",
            )
            (root / "primers.bed").write_text(
                "vv_ambiguous_consensus\t10\t30\tvv_0_LEFT\t1\t+\tACGTACGTACGTACGTACGT\n"
                "vv_ambiguous_consensus\t40\t60\tvv_0_PROBE\t1\t-\tACGTACGTACGTACGTACGT\n"
                "vv_ambiguous_consensus\t80\t100\tvv_0_RIGHT\t1\t-\tACGTACGTACGTACGTACGT\n"
                "vv_ambiguous_consensus\t110\t130\tvv_1_LEFT\t2\t+\tACGTACGTACGTACGTACGT\n"
                "vv_ambiguous_consensus\t140\t160\tvv_1_PROBE\t2\t+\tACGTACGTACGTACGTACGT\n"
                "vv_ambiguous_consensus\t180\t200\tvv_1_RIGHT\t2\t-\tACGTACGTACGTACGTACGT\n",
                encoding="utf-8",
            )
            header = "qpcr_scheme\toligo_type\tstart\tstop\tseq\tsize\tgc_best\ttemp_best\tmean_gc\tmean_temp\tpenalty\toff_target_amplicons\n"
            rows = []
            for scheme, start in (("vv_0", 11), ("vv_1", 111)):
                rows.extend([
                    f"{scheme}\tLEFT\t{start}\t{start+19}\tACGTACGTACGTACGTACGT\t20\t50\t60\t50\t60\t1\tNo",
                    f"{scheme}\tPROBE\t{start+30}\t{start+49}\tACGTACGTACGTACGTACGT\t20\t50\t67\t50\t67\t1\tNo",
                    f"{scheme}\tRIGHT\t{start+70}\t{start+89}\tACGTACGTACGTACGTACGT\t20\t50\t60\t50\t60\t1\tNo",
                ])
            (root / "qpcr_primers.tsv").write_text(header + "\n".join(rows) + "\n", encoding="utf-8")
            target, warnings = normalize_varvamp_outputs(
                root, mode="qpcr", source_input_id=INPUT_ID, target_id=str(uuid.uuid4()),
                label="synthetic", reference_path="native/input/ambiguous_consensus.fasta", minimum=70, maximum=200,
            )
            self.assertEqual(warnings, [])
            self.assertEqual([a["status"] for a in target["assays"]], ["selected", "alternative"])
            self.assertTrue(all(a["pool"] is None for a in target["assays"]))
            reverse_probe = next(o for o in target["oligos"] if o["role"] == "probe" and o["start"] == 40)
            self.assertEqual(reverse_probe["strand"], "-")
            for assay in target["assays"]:
                roles = {o["role"] for o in target["oligos"] if assay["id"] in o["assayIDs"]}
                self.assertEqual(roles, {"forward", "reverse", "probe"})


class VarvampQpcrOffTargetRankingTests(unittest.TestCase):
    """QPCR-SCREEN-DOES-NOT-STEER. varVAMP means to put an assay with an off-target amplicon last, but its qpcr.py sorts
    on a key its BLAST step never sets, so its table does not. LGE selects rank 1, so a clean assay is selected whenever
    one exists."""

    OLIGO = "ACGTACGTACGTACGTACGT"

    def ranked(self, assays):
        """Normalize a qPCR folder of (name, off_target_amplicons, penalty) and return (name, rank, status) by rank."""
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "ambiguous_consensus.fasta").write_text(
                ">vv_ambiguous_consensus\n" + "ACGT" * 150 + "\n", encoding="utf-8")
            amplicons, primers, primer_rows, design_rows = [], [], [], []
            for index, (name, flag, penalty) in enumerate(assays):
                base = index * 100
                amplicons.append(f"vv_ambiguous_consensus\t{base + 10}\t{base + 100}\t{name}\t{index + 1}\t.\n")
                for suffix, strand, start in (("LEFT", "+", base + 10), ("PROBE", "-", base + 40), ("RIGHT", "-", base + 80)):
                    primers.append(
                        f"vv_ambiguous_consensus\t{start}\t{start + 20}\t{name}_{suffix}\t{index + 1}\t{strand}\t{self.OLIGO}\n")
                    primer_rows.append(
                        f"{name}\t{suffix}\t{start + 1}\t{start + 20}\t{self.OLIGO}\t20\t50\t60\t50\t60\t{penalty}\t{flag}\n")
                design_rows.append(f"{name}\t{flag}\t{penalty}\t-1.0\t90\t{base + 11}\t{base + 100}\t{self.OLIGO}\n")
            (root / "amplicons.bed").write_text("".join(amplicons), encoding="utf-8")
            (root / "primers.bed").write_text("".join(primers), encoding="utf-8")
            (root / "qpcr_primers.tsv").write_text(
                "qpcr_scheme\toligo_type\tstart\tstop\tseq\tsize\tgc_best\ttemp_best\tmean_gc\tmean_temp\tpenalty\t"
                "off_target_amplicons\n" + "".join(primer_rows), encoding="utf-8")
            (root / "qpcr_design.tsv").write_text(
                "qpcr_scheme\toff_target_amplicons\tpenalty\tdeltaG\tlength\tstart\tstop\tseq\n" + "".join(design_rows),
                encoding="utf-8")
            target, _warnings = normalize_varvamp_outputs(
                root, mode="qpcr", source_input_id=INPUT_ID, target_id=str(uuid.uuid4()),
                label="synthetic", reference_path="native/input/ambiguous_consensus.fasta", minimum=70, maximum=200,
            )
        return [(a["nativeMetadata"]["ampliconID"], a["rank"], a["status"]) for a in target["assays"]]

    def test_a_flagged_assay_ranks_below_a_clean_one_whatever_its_penalty(self):
        self.assertEqual(
            self.ranked([("varVAMP_0", "Yes", 1.0), ("varVAMP_1", "No", 2.0)]),
            [("varVAMP_1", 1, "selected"), ("varVAMP_0", 2, "alternative")])

    def test_assays_keep_penalty_order_within_the_clean_group_and_within_the_flagged_group(self):
        names = [name for name, _rank, _status in self.ranked([
            ("varVAMP_0", "Yes", 1.0), ("varVAMP_1", "No", 5.0), ("varVAMP_2", "Yes", 0.5), ("varVAMP_3", "n.d.", 3.0)])]
        self.assertEqual(names, ["varVAMP_3", "varVAMP_1", "varVAMP_2", "varVAMP_0"])

    def test_with_every_assay_clean_the_order_is_penalty_then_table_order(self):
        self.assertEqual(
            self.ranked([("varVAMP_0", "No", 3.0), ("varVAMP_1", "n.d.", 1.0), ("varVAMP_2", "No", 1.0)]),
            [("varVAMP_1", 1, "selected"), ("varVAMP_2", 2, "alternative"), ("varVAMP_0", 3, "alternative")])


class SpanBoundWarningTests(unittest.TestCase):
    """G1. An amplicon a few bp outside the requested size range stays in the scheme and the run says so."""

    # Real rows of varVAMP 1.3.2 on the 29,827 nt SARS-CoV-2 consensus with -ol 360 -ml 440.
    # Each row is name, pool, amplicon BED interval, LEFT BED interval and sequence, RIGHT likewise.
    REAL_ROWS = (
        ("varVAMP_0", "1", (7, 401), (7, 31, "CAACCAACTTTCGATCTCTTGTAG"), (380, 401, "ACTAAGCCACAAGTGCCATCT")),
        ("varVAMP_48", "1", (13145, 13499), (13145, 13168, "GGTCAGGCAATAACAGTTACACC"), (13477, 13499, "CGACATCAGTACTAGTGCCTGT")),
        ("varVAMP_63", "2", (17285, 17729), (17285, 17305, "ATGCATTGCCTGAGACGACA"), (17707, 17729, "CTTTTCTCCAAGCAGGGTTACG")),
    )
    CONSENSUS = "ACGT" * 7456 + "ACG"
    TSV_HEADER = (
        "amlicon_name\tamplicon_length\tprimer_name\tprimer_name_all_primers\tpool\tstart\tstop\tseq\tsize"
        "\tgc_best\ttemp_best\tmean_gc\tmean_temp\tpenalty\toff_target_amplicons\n"
    )

    @classmethod
    def write_varvamp_folder(cls, root: Path, rows) -> None:
        (root / "ambiguous_consensus.fasta").write_text(
            ">varVAMP_ambiguous_consensus\n" + cls.CONSENSUS + "\n", encoding="utf-8")
        amplicons, primers, table = [], [], [cls.TSV_HEADER]
        for name, pool, (start, end), left, right in rows:
            amplicons.append(f"varVAMP_ambiguous_consensus\t{start}\t{end}\t{name}\t{pool}\t.\n")
            for index, (suffix, strand, (oligo_start, oligo_end, sequence)) in enumerate(
                (("LEFT", "+", left), ("RIGHT", "-", right))
            ):
                oligo = f"{name}_{suffix}"
                primers.append(
                    f"varVAMP_ambiguous_consensus\t{oligo_start}\t{oligo_end}\t{oligo}\t{pool}\t{strand}\t{sequence}\n")
                table.append(
                    f"{name}\t{end - start}\t{oligo}\t{suffix}_{index}\t{pool}\t{oligo_start + 1}\t{oligo_end}"
                    f"\t{sequence}\t{len(sequence)}\t50.0\t60.0\t50.0\t60.0\t1.0\tn.d.\n")
        (root / "amplicons.bed").write_text("".join(amplicons), encoding="utf-8")
        (root / "primers.bed").write_text("".join(primers), encoding="utf-8")
        (root / "primers.tsv").write_text("".join(table), encoding="utf-8")

    def normalize_rows(self, rows, *, minimum=360, maximum=440):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self.write_varvamp_folder(root, rows)
            return normalize_varvamp_outputs(
                root, mode="tiled", source_input_id=INPUT_ID, target_id=str(uuid.uuid4()),
                label="sars2-3", reference_path="native/input/ambiguous_consensus.fasta",
                minimum=minimum, maximum=maximum,
            )

    def test_varvamp_keeps_the_scheme_and_names_both_amplicons_outside_the_band(self):
        target, warnings = self.normalize_rows(self.REAL_ROWS)
        self.assertEqual(target["referenceLength"], 29827)
        self.assertEqual([a["end"] - a["start"] for a in target["assays"]], [394, 354, 444])
        self.assertEqual(len(warnings), 1, warnings)
        for expected in ("2 of 3 amplicons", "varVAMP_48", "354", "varVAMP_63", "444", "360", "440"):
            self.assertIn(expected, warnings[0])
        self.assertNotIn("varVAMP_0", warnings[0])

    def test_varvamp_smallest_case_is_one_amplicon_below_the_band(self):
        target, warnings = self.normalize_rows(self.REAL_ROWS[1:2])
        self.assertEqual([a["end"] - a["start"] for a in target["assays"]], [354])
        self.assertEqual(len(warnings), 1, warnings)
        for expected in ("1 of 1 amplicon", "varVAMP_48", "354", "360", "440"):
            self.assertIn(expected, warnings[0])

    def test_varvamp_amplicons_inside_the_band_give_no_warning(self):
        target, warnings = self.normalize_rows(self.REAL_ROWS[:1])
        self.assertEqual([a["end"] - a["start"] for a in target["assays"]], [394])
        self.assertEqual(warnings, [])

    def test_span_bound_warnings_counts_inclusive_bounds_and_names_each_amplicon(self):
        warnings = adapter_common.span_bound_warnings(
            [("amp_low_edge", 360), ("amp_high_edge", 440), ("amp_below", 359), ("amp_above", 441)],
            minimum=360, maximum=440, engine="varVAMP")
        self.assertEqual(len(warnings), 1, warnings)
        for expected in ("2 of 4 amplicons are", "amp_below is 359 bp", "amp_above is 441 bp", "360 to 440 bp", "varVAMP"):
            self.assertIn(expected, warnings[0])
        for absent in ("amp_low_edge", "amp_high_edge"):
            self.assertNotIn(absent, warnings[0])
        self.assertEqual(
            adapter_common.span_bound_warnings([("amp_low_edge", 360)], minimum=360, maximum=440, engine="varVAMP"), [])
        self.assertEqual(adapter_common.span_bound_warnings([], minimum=360, maximum=440, engine="varVAMP"), [])

    def test_span_bound_warnings_still_refuses_an_invalid_range(self):
        with self.assertRaises(AdapterError) as raised:
            adapter_common.span_bound_warnings([("amp_one", 400)], minimum=440, maximum=360, engine="varVAMP")
        self.assertEqual(raised.exception.code, "invalid_amplicon_range")

    @staticmethod
    def write_olivar_folder(root: Path, *, title="scheme", fasta_name="scheme_ref.fasta", reference="scheme") -> None:
        (root / fasta_name).write_text(">ref\n" + "A" * 250 + "\n", encoding="utf-8")
        with (root / f"{title}.csv").open("w", newline="", encoding="utf-8") as handle:
            writer = csv.DictWriter(handle, fieldnames=[
                "reference", "amplicon_id", "pool", "fP", "rP", "start",
                "insert_start", "insert_end", "end", "amplicon", "insert", "fP_full", "rP_full",
            ])
            writer.writeheader()
            writer.writerow({
                "reference": reference, "amplicon_id": "scheme_1", "pool": "1",
                "fP": "ACGTR", "rP": "TGCAY", "start": "11", "insert_start": "16",
                "insert_end": "204", "end": "208", "amplicon": "A" * 198,
                "insert": "A" * 189, "fP_full": "ACGTR", "rP_full": "TGCAY",
            })
        (root / f"{title}.primer.bed").write_text(
            "scheme\t10\t15\tscheme_1_LEFT_1\t1\t+\tACGTR\n"
            "scheme\t204\t208\tscheme_1_RIGHT_1\t1\t-\tTGCAY\n",
            encoding="utf-8",
        )

    def normalize_olivar(self, *, minimum, maximum):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self.write_olivar_folder(root)
            return normalize_olivar_outputs(
                root, title="scheme", source_input_id=INPUT_ID, target_id=str(uuid.uuid4()),
                label="synthetic", reference_path="native/input/scheme_ref.fasta",
                minimum=minimum, maximum=maximum,
            )

    def test_olivar_keeps_the_scheme_and_names_the_amplicon_outside_the_band(self):
        target, warnings = self.normalize_olivar(minimum=200, maximum=220)
        self.assertEqual([(a["start"], a["end"]) for a in target["assays"]], [(10, 208)])
        self.assertEqual(len(warnings), 1, warnings)
        for expected in ("1 of 1 amplicon", "scheme_1", "198", "200", "220", "Olivar"):
            self.assertIn(expected, warnings[0])

    def test_olivar_amplicons_inside_the_band_give_no_warning(self):
        target, warnings = self.normalize_olivar(minimum=180, maximum=220)
        self.assertEqual(len(target["assays"]), 1)
        self.assertEqual(warnings, [])

    def test_varvamp_run_adds_the_warning_to_the_lge_notes_of_its_input(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            request = base_request(root, engine="varvamp", mode="tiled")
            request["options"].update({
                "nominalAmpliconLength": 400, "minimumAmpliconLength": 360, "maximumAmpliconLength": 440,
            })
            fasta(Path(request["inputs"][0]["path"]), (self.CONSENSUS, self.CONSENSUS))
            request = validate_request(request)
            stage = root / "stage"
            stage.mkdir()
            alignment = types.SimpleNamespace(process_alignment=lambda aligned, threshold: (aligned, []))

            def main():
                native_dir = Path(sys.argv[-1])
                alignment.process_alignment("aligned", 0.99)
                native_dir.mkdir(parents=True)
                self.write_varvamp_folder(native_dir, self.REAL_ROWS)
                (native_dir / "varvamp_log.txt").write_text(
                    "WARNING: coverage < 70 %. Possible solutions:\n\t - lower threshold\n", encoding="utf-8")

            runtime = {
                "modules": {"command": types.SimpleNamespace(__file__=__file__, main=main), "alignment": alignment},
                "distribution": "test::varvamp=1.3.2=fake",
                "modulePath": __file__,
            }
            with mock.patch("varvamp_adapter.verify_runtime", return_value=runtime):
                from varvamp_adapter import run_varvamp
                results, _, _, _, resolution = run_varvamp(request, stage, {"nativeEvents": []})
            self.assertEqual([len(result["targets"][0]["assays"]) for result in results], [3])
            # The span warning is LGE's line (VARVAMP-LGE-RANK-NOTE-AS-TOOL-WARNING), so only varVAMP's log line
            # stays under nativeWarnings.
            diagnostics = resolution["coverageDiagnostics"][INPUT_ID]
            native_warnings = diagnostics["nativeWarnings"]
            self.assertEqual(len(native_warnings), 1, native_warnings)
            self.assertIn("coverage < 70 %", native_warnings[0])
            lge_notes = diagnostics["lgeNotes"]
            self.assertEqual(len(lge_notes), 1, lge_notes)
            for expected in ("varVAMP_48", "354", "varVAMP_63", "444"):
                self.assertIn(expected, lge_notes[0])

    def test_olivar_run_returns_the_warning_in_its_resolution(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            request = base_request(root, engine="olivar", mode="tiled")
            request["options"].update({
                "nominalAmpliconLength": 210, "minimumAmpliconLength": 200, "maximumAmpliconLength": 220,
            })
            request = validate_request(request)
            stage = root / "stage"
            stage.mkdir()
            name = f"input-{INPUT_ID}"

            def tile(modules, ref_input, design_dir, design_title, options, recorder, grouping, input_ids):
                design_dir.mkdir(parents=True)
                self.write_olivar_folder(design_dir, title=design_title, fasta_name=f"{name}_ref.fasta", reference="ref")

            runtime = {
                "modules": {"tiling_helper": types.SimpleNamespace(__file__=__file__), "main": types.SimpleNamespace()},
                "distribution": "test::olivar=1.3.3=fake",
                "modulePath": __file__,
            }
            import olivar_adapter
            with mock.patch("olivar_adapter.verify_runtime", return_value=runtime), \
                    mock.patch("olivar_adapter.install_pair_guard", return_value=lambda *args: None), \
                    mock.patch("olivar_adapter.capture_msa_projection", return_value=("A" * 250, "A" * 250, [])), \
                    mock.patch("olivar_adapter._build_reference", return_value=False), \
                    mock.patch("olivar_adapter._invoke_tiling", side_effect=tile):
                results, _, resolution = olivar_adapter.run_olivar(request, stage, {"nativeEvents": []})
            self.assertEqual([len(result["targets"][0]["assays"]) for result in results], [1])
            native_warnings = resolution["coverageDiagnostics"][INPUT_ID]["nativeWarnings"]
            self.assertEqual(len(native_warnings), 1, native_warnings)
            for expected in ("scheme_1", "198", "200", "220"):
                self.assertIn(expected, native_warnings[0])


class BlastDatabaseWhitespaceTests(unittest.TestCase):
    """BLAST reads whitespace in -db as a list of databases, so a project path
    such as "Primer Design.lungfish" must never reach the native engines."""

    @staticmethod
    def spaced_database(root: Path) -> tuple[Path, list[Path]]:
        directory = root / "Primer Design.lungfish" / "Analyses" / ".primer-scheme-run" / "blast"
        directory.mkdir(parents=True)
        prefix = directory / "screening-db"
        components = []
        for suffix in (".nhr", ".nin", ".nsq"):
            component = Path(str(prefix) + suffix)
            component.write_bytes(("fixture" + suffix).encode())
            components.append(component)
        return prefix, components

    def assert_resolves_to_database(self, handed: str, components: list[Path]) -> None:
        self.assertFalse(any(character.isspace() for character in handed), handed)
        for component in components:
            suffix = component.name[len("screening-db"):]
            self.assertEqual(Path(handed + suffix).resolve(), component.resolve())

    def test_varvamp_hands_blast_a_whitespace_free_database_prefix(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            prefix, components = self.spaced_database(root)
            request = base_request(root / "Primer Design.lungfish", engine="varvamp", mode="single")
            request["options"]["blastDatabasePath"] = str(prefix)
            request = validate_request(request)
            stage = root / "Primer Design.lungfish" / "stage"
            stage.mkdir()
            observed = {}

            class Stop(Exception):
                pass

            def main():
                argv = list(sys.argv)
                observed["db"] = argv[argv.index("-db") + 1]
                observed["resolved"] = {
                    suffix: Path(observed["db"] + suffix).resolve() for suffix in (".nhr", ".nin", ".nsq")
                }
                raise Stop()

            runtime = {
                "modules": {
                    "command": types.SimpleNamespace(__file__=__file__, main=main),
                    "alignment": types.SimpleNamespace(process_alignment=lambda alignment, threshold: (alignment, [])),
                },
                "distribution": "test::varvamp=1.3.2=fake",
                "modulePath": __file__,
            }
            with mock.patch("varvamp_adapter.verify_runtime", return_value=runtime):
                from varvamp_adapter import run_varvamp
                with self.assertRaises(Stop):
                    run_varvamp(request, stage, {"nativeEvents": []})
            handed = observed["db"]
            self.assertFalse(any(character.isspace() for character in handed), handed)
            for component in components:
                self.assertEqual(observed["resolved"][component.name[len("screening-db"):]], component.resolve())
            self.assertFalse(Path(handed + ".nsq").exists(), "run-scoped BLAST alias must be removed")
            self.assertTrue(all(component.is_file() for component in components))

    def test_olivar_build_hands_blast_a_whitespace_free_database_prefix(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            prefix, components = self.spaced_database(root)
            observed = {}

            def run_preprocess(msa_path, msa_filename, out_prefix, n_cpu, min_var, deg):
                fasta_path = Path(out_prefix) / f"{msa_filename}_consensus.fasta"
                variant_path = Path(out_prefix) / f"{msa_filename}_var.csv"
                fasta_path.write_text(f">{msa_filename}\n" + "A" * 500 + "\n", encoding="utf-8")
                variant_path.write_text("position,reference,alternative,frequency\n", encoding="utf-8")
                return str(fasta_path), str(variant_path)

            def run_build(fasta_path, msa_path, var_path, blast_db, *args, **kwargs):
                observed["db"] = blast_db
                self.assert_resolves_to_database(blast_db, components)

            fake_main = types.SimpleNamespace(__file__=__file__, run_preprocess=run_preprocess, run_build=run_build)
            msa_path = root / "Primer Design.lungfish" / "primary.aligned.fasta"
            fasta(msa_path, ("A" * 500, "A" * 500))
            out_path = root / "Primer Design.lungfish" / "out"
            out_path.mkdir()
            recorder = {"nativeEvents": []}
            _build_reference(
                {"main": fake_main}, msa_path=msa_path, out_path=out_path, title="input-one", workers=1,
                minimum_variant_frequency=0.01, degenerate=False, blast_database=str(prefix), recorder=recorder,
            )
            self.assertIn("db", observed)
            self.assertFalse(Path(observed["db"] + ".nsq").exists(), "run-scoped BLAST alias must be removed")

    def test_whitespace_free_prefix_passes_through_unchanged(self):
        with tempfile.TemporaryDirectory() as td:
            prefix = Path(td) / "screening-db"
            for suffix in (".nhr", ".nin", ".nsq"):
                Path(str(prefix) + suffix).write_bytes(b"fixture")
            if any(character.isspace() for character in str(prefix)):
                self.skipTest("temporary directory path contains whitespace")
            with adapter_common.whitespace_free_blast_prefix(str(prefix)) as handed:
                self.assertEqual(handed, str(prefix))
            with adapter_common.whitespace_free_blast_prefix(None) as handed:
                self.assertIsNone(handed)


class NativeEnvironmentTests(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("LUNGFISH_NATIVE_ADAPTER_INTEGRATION") == "1", "native integration opt-in")
    def test_pinned_runtime_source_verification_and_spawned_config(self):
        # This test is run explicitly under each pinned environment. It checks
        # the actual import, source hash verification, and spawn inheritance.
        if importlib.util.find_spec("olivar"):
            from olivar_adapter import verify_runtime as verify_olivar
            verified = verify_olivar()
            self.assertEqual(verified["version"], "1.3.3")
            expected_distribution = "bioconda::olivar=1.3.3=pyhdfd78af_3"
        elif importlib.util.find_spec("varvamp"):
            from varvamp_adapter import verify_runtime as verify_varvamp, spawned_config_probe
            verified = verify_varvamp()
            self.assertEqual(verified["version"], "1.3.2")
            expected_distribution = "bioconda::varvamp=1.3.2=pyhdfd78af_0"
            with tempfile.TemporaryDirectory() as td:
                config = Path(td) / "config.py"
                generate_varvamp_config(config, mode="qpcr", minimum=81, maximum=159, overrides={})
                self.assertEqual(spawned_config_probe(config), [81, 159])
        else:
            self.fail("test must run in a pinned Olivar or varVAMP runtime")
        self.assertEqual(verified["distribution"], expected_distribution)
        self.assertEqual(Path(verified["environmentPrefix"]), Path(sys.prefix).resolve())
        record = verified["condaPackageRecord"]
        self.assertIsNotNone(record)
        record_path = Path(record["path"])
        self.assertEqual(record["sha256"], sha256_file(record_path))
        self.assertEqual(record["byteSize"], record_path.stat().st_size)
        self.assertEqual(record["channel"], "bioconda")
        first_source = verified["sourceVerification"][0]
        self.assertEqual(first_source["byteSize"], Path(first_source["path"]).stat().st_size)

    @unittest.skipUnless(os.environ.get("LUNGFISH_NATIVE_ADAPTER_INTEGRATION") == "1", "native integration opt-in")
    def test_makeblastdb_prefix_component_inventory(self):
        executable = shutil.which("makeblastdb")
        self.assertIsNotNone(executable)
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            source = root / "source.fasta"
            source.write_text(">synthetic\n" + "ACGT" * 40 + "\n", encoding="utf-8")
            prefix = root / "synthetic-db"
            completed = subprocess.run(
                [executable, "-dbtype", "nucl", "-in", str(source), "-out", str(prefix)],
                text=True, capture_output=True, timeout=30,
                env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"},
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)
            self.assertEqual(adapter_common.validate_blast_database_prefix(str(prefix), "blastDatabasePath"), str(prefix))
            components = adapter_common.blast_database_components(prefix)
            self.assertTrue({"nhr", "nin", "nsq"} <= {path.suffix.removeprefix(".") for path in components})
            self.assertTrue(all(path.is_file() and not path.is_symlink() for path in components))

    @unittest.skipUnless(os.environ.get("LUNGFISH_NATIVE_ADAPTER_DESIGN") == "1", "real native design opt-in")
    def test_real_native_adapter_call_publishes_normalized_provenance(self):
        # Deterministic, non-biological in-memory sequence fixture.
        state = 0x5EED
        bases = []
        for _ in range(1200):
            state = (1103515245 * state + 12345) & 0x7FFFFFFF
            bases.append("ACGT"[(state >> 8) & 3])
        sequence = "".join(bases)
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            input_path = root / "synthetic.fasta"
            if importlib.util.find_spec("olivar"):
                engine, version, mode = "olivar", "1.3.3", "tiled"
                nominal, minimum, maximum = 220, 180, 260
            elif importlib.util.find_spec("varvamp"):
                engine, version = "varvamp", "1.3.2"
                mode = os.environ.get("LUNGFISH_NATIVE_VARVAMP_MODE", "single")
                self.assertIn(mode, {"single", "tiled", "qpcr"})
                nominal, minimum, maximum = (135, 70, 200) if mode == "qpcr" else (220, 180, 260)
            else:
                self.fail("test must run in a pinned Olivar or varVAMP runtime")
            degenerate = engine == "olivar" and os.environ.get("LUNGFISH_NATIVE_OLIVAR_DEGENERATE") == "1"
            if degenerate:
                second = list(sequence)
                for index in (211, 487, 823, 1019):
                    second[index] = "ACGT"[("ACGT".index(second[index]) + 1) % 4]
                fasta(input_path, (sequence, "".join(second)))
            else:
                fasta(input_path, (sequence, sequence))
            request = {
                "schemaVersion": 1,
                "engine": engine,
                "engineVersion": version,
                "analysisID": ANALYSIS_ID,
                "runID": RUN_ID,
                "resultID": RESULT_ID,
                "mode": mode,
                "grouping": "perInput",
                "inputs": [{"id": INPUT_ID, "label": "synthetic", "path": str(input_path)}],
                "outputDirectory": str(root / "output"),
                "options": {
                    "nominalAmpliconLength": nominal,
                    "minimumAmpliconLength": minimum,
                    "maximumAmpliconLength": maximum,
                    "workers": 1,
                },
            }
            if mode == "qpcr":
                request["options"].update({
                    "cumulativeConsensusThreshold": 0.95,
                    "maximumProbeAmbiguities": 1,
                    "qpcrTestCount": 5,
                })
            if degenerate:
                request["options"]["degenerate"] = True
            request_path = root / "request.json"
            request_path.write_text(json.dumps(request), encoding="utf-8")
            completed = subprocess.run(
                [sys.executable, str(ADAPTER / "run.py"), "--request", str(request_path)],
                text=True,
                capture_output=True,
                timeout=90,
                env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"},
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)
            output = root / "output"
            result = json.loads((output / "adapter-result-v1.json").read_text(encoding="utf-8"))
            provenance = json.loads((output / "provenance-v1.json").read_text(encoding="utf-8"))
            self.assertEqual(provenance["exitStatus"], 0)
            self.assertEqual(provenance["adapterSHA256"], adapter_sha256(ADAPTER))
            self.assertEqual(provenance["outputs"], result["artifacts"])
            self.assertTrue(provenance["inputIntegrity"]["unchanged"])
            self.assertEqual(provenance["runtime"]["environmentPrefix"], str(Path(sys.prefix).resolve()))
            self.assertIsNotNone(provenance["runtime"]["condaPackageRecord"])
            self.assertEqual(Path(provenance["command"]["pathMappings"][0]["durablePrefix"]), output)
            request_snapshot = provenance["command"]["durableReplay"]["requestSnapshot"]
            self.assertTrue((output / request_snapshot["path"]).is_file())
            for key in ("MPLCONFIGDIR", "XDG_CACHE_HOME", "TMPDIR"):
                self.assertIn(".adapter-stage-", provenance["command"]["environment"][key])
            self.assertTrue(provenance["nativeEvents"])
            self.assertTrue(all(event["status"] == "succeeded" for event in provenance["nativeEvents"]))
            if engine == "olivar":
                self.assertEqual(provenance["command"]["nativeInvocations"], [])
                by_function = {event["function"]: event for event in provenance["nativeEvents"]}
                self.assertTrue({"verify_runtime", "install_pair_guard", "MSA", "_get_consensus", "run_preprocess", "run_build", "tiling"} <= set(by_function))
                self.assertEqual(
                    set(by_function["tiling"]["arguments"]),
                    {"ref_path", "out_path", "title", "max_amp_len", "min_amp_len", "w_egc", "w_lc", "w_ns", "w_var", "w_sensi", "w_combi", "temperature", "salinity", "dG_max", "min_GC", "max_GC", "min_complexity", "max_len", "check_var", "fP_prefix", "rP_prefix", "seed", "threads", "iterMul", "deg"},
                )
                durable_output = by_function["tiling"]["durableArguments"]["out_path"]
                self.assertTrue((output / durable_output["path"]).is_dir())
            else:
                self.assertTrue(provenance["command"]["nativeInvocations"])
                command_event = next(event for event in provenance["nativeEvents"] if event["function"] == "main")
                durable_config = command_event["durableArguments"]["environment"]["VARVAMP_CONFIG"]
                self.assertTrue((output / durable_config["path"]).is_file())
            self.assertEqual(result["engine"], engine)
            self.assertTrue(result["results"][0]["targets"][0]["assays"])
            for artifact in result["artifacts"]:
                artifact_path = output / artifact["path"]
                self.assertTrue(artifact_path.is_file())
                self.assertEqual(artifact_path.stat().st_size, artifact["byteSize"])


    @unittest.skipUnless(os.environ.get("LUNGFISH_NATIVE_ADAPTER_DESIGN") == "1", "real native design opt-in")
    def test_real_native_blast_screening_under_project_path_with_space(self):
        makeblastdb = shutil.which("makeblastdb")
        self.assertIsNotNone(makeblastdb)
        state = 0x5EED
        bases = []
        for _ in range(1200):
            state = (1103515245 * state + 12345) & 0x7FFFFFFF
            bases.append("ACGT"[(state >> 8) & 3])
        sequence = "".join(bases)
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            project = root / "Primer Design.lungfish" / "Analyses"
            project.mkdir(parents=True)
            # LGE builds the database in a whitespace-free location, then snapshots
            # it into the run directory under the project.
            build = root / "build"
            build.mkdir()
            (build / "screen.fasta").write_text(">offtarget\n" + sequence[::-1] + "\n", encoding="utf-8")
            completed = subprocess.run(
                [makeblastdb, "-dbtype", "nucl", "-in", str(build / "screen.fasta"), "-out", str(build / "screening-db")],
                text=True, capture_output=True, timeout=30,
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)
            snapshot = project / ".primer-scheme-run" / "blast"
            snapshot.mkdir(parents=True)
            for component in build.glob("screening-db.*"):
                shutil.copy2(component, snapshot / component.name)
            prefix = snapshot / "screening-db"
            input_path = project / "synthetic.fasta"
            fasta(input_path, (sequence, sequence))
            if importlib.util.find_spec("olivar"):
                engine, version, mode = "olivar", "1.3.3", "tiled"
                nominal, minimum, maximum = 220, 180, 260
            elif importlib.util.find_spec("varvamp"):
                engine, version, mode = "varvamp", "1.3.2", "qpcr"
                nominal, minimum, maximum = 135, 70, 200
            else:
                self.fail("test must run in a pinned Olivar or varVAMP runtime")
            request = {
                "schemaVersion": 1, "engine": engine, "engineVersion": version,
                "analysisID": ANALYSIS_ID, "runID": RUN_ID, "resultID": RESULT_ID,
                "mode": mode, "grouping": "perInput",
                "inputs": [{"id": INPUT_ID, "label": "synthetic", "path": str(input_path)}],
                "outputDirectory": str(project / "output"),
                "options": {
                    "nominalAmpliconLength": nominal, "minimumAmpliconLength": minimum,
                    "maximumAmpliconLength": maximum, "workers": 1,
                    "blastDatabasePath": str(prefix),
                },
            }
            if mode == "qpcr":
                request["options"].update({
                    "cumulativeConsensusThreshold": 0.95, "maximumProbeAmbiguities": 1, "qpcrTestCount": 5,
                })
            request_path = project / "request.json"
            request_path.write_text(json.dumps(request), encoding="utf-8")
            completed = subprocess.run(
                [sys.executable, str(ADAPTER / "run.py"), "--request", str(request_path)],
                text=True, capture_output=True, timeout=300,
                env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"},
            )
            self.assertEqual(completed.returncode, 0, completed.stderr[-4000:])
            provenance = json.loads((project / "output/provenance-v1.json").read_text(encoding="utf-8"))
            self.assertTrue(provenance["inputIntegrity"]["unchanged"])
            self.assertEqual({item["prefix"] for item in provenance["auxiliaryInputs"]}, {str(prefix)})
            function = "run_build" if engine == "olivar" else "main"
            event = next(event for event in provenance["nativeEvents"] if event["function"] == function)
            self.assertEqual(event["arguments"]["blastDatabasePath"], str(prefix))
            if engine == "varvamp":
                log = (project / "output/logs/native-stdout.txt").read_text(encoding="utf-8")
                self.assertIn("primerBLAST", log)


if __name__ == "__main__":
    unittest.main()
