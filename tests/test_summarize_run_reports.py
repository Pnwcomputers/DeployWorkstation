"""Exercise the operator-facing CLI with synthetic schema-v1 inputs."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from uuid import UUID

CLI = Path(__file__).resolve().parents[1] / "tools" / "summarize_run_reports.py"


class RollupTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.left, self.right = [Path(tmp.name) / name for name in ("batch A", "batch B")]
        for folder in (self.left, self.right):
            folder.mkdir()

    def fixture(self, directory, number=1, encoding="utf-8", **changes):
        run_id = str(UUID(int=number))
        report = dict(
            SchemaVersion=1, RunId=run_id, ComputerName="SECRET-HOST",
            OverallStatus="SUCCESS", Mode="DEPLOY", ExitCode=0,
            RebootNeeded=False, FatalError="", Results=[],
        )
        report.update(changes)
        path = directory / f"DeployWorkstation-{run_id}.json"
        path.write_text(json.dumps(report), encoding=encoding)
        return path

    def rollup(self, *folders):
        result = subprocess.run(
            [sys.executable, str(CLI), *map(str, folders)],
            text=True, capture_output=True, check=False,
        )
        self.assertEqual(result.stderr, "")
        self.assertNotIn("SECRET", result.stdout)
        self.assertNotIn(str(self.left), result.stdout)
        return result.returncode, json.loads(result.stdout)

    def test_encodings_dedup_and_failed_run(self):
        self.fixture(self.left)
        copy = self.fixture(self.right, encoding="utf-8-sig")
        copy.write_text(json.dumps(json.loads(copy.read_text(encoding="utf-8-sig")), sort_keys=True, indent=2),
                        encoding="utf-8-sig")
        self.fixture(self.right, 2, OverallStatus="FAILED", ExitCode=1,
                     Mode="UPDATE", RebootNeeded=True, FatalError="SECRET")
        (self.right / "case result.json").write_text("{}")
        code, out = self.rollup(self.left, self.right)
        self.assertEqual(code, 0)
        self.assertEqual(out["valid_runs"], 2)
        self.assertEqual(out["outcomes"], {"SUCCESS": 1, "WARNING": 0, "FAILED": 1})
        self.assertEqual(out["reboot_needed"], 1)
        self.assertEqual(out["coverage"]["duplicate_copies"], 1)
        self.assertTrue(copy.read_bytes().startswith(b"\xef\xbb\xbf"))

    def test_conflicting_copies_are_excluded_in_either_order(self):
        self.fixture(self.left)
        self.fixture(self.right, RebootNeeded=True)
        self.fixture(self.right, 2, OverallStatus="WARNING", ExitCode=2)
        result = self.rollup(self.left, self.right)
        self.assertEqual(result, self.rollup(self.right, self.left))
        code, out = result
        self.assertEqual(code, 2)
        self.assertEqual(out["valid_runs"], 1)
        self.assertEqual(out["coverage"]["conflicting_run_ids"], 1)

    def test_invalid_files_and_unavailable_folder(self):
        self.fixture(self.left, 1, SchemaVersion=True)
        self.fixture(self.left, 2, Results=None)
        self.fixture(self.left, 3, SchemaVersion=2)
        self.fixture(self.left, 4).write_bytes(b"{")
        self.fixture(self.left, 5, ExitCode=2)
        self.fixture(self.left, 6).write_bytes(b"x" * (8 * 1024 * 1024 + 1))
        self.fixture(self.left, 7).write_text('{"SchemaVersion":1,"SchemaVersion":1}')
        self.fixture(self.left, 8, RunId=str(UUID(int=9)))
        code, out = self.rollup(self.left, self.right / "not here")
        self.assertEqual(code, 2)
        self.assertEqual(out["valid_runs"], 0)
        self.assertEqual(out["coverage"]["invalid_files"], 8)
        self.assertEqual(out["coverage"]["unreadable_directories"], 1)

    def test_empty_is_not_success(self):
        code, out = self.rollup(self.left)
        self.assertEqual(code, 1)
        self.assertEqual(out["state"], "empty")


if __name__ == "__main__":
    unittest.main()
