"""Exercise the exporter and launcher with a miniature app. No build or desktop required."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


EXPORT = Path(__file__).resolve().parents[1] / "tools/export-worker-snapshots.sh"
APP = "Build/Products/Debug/Signalbox Worker.app/Contents/MacOS/Signalbox Worker"


class SnapshotExport(unittest.TestCase):
    def setUp(self):
        scratch = Path.home() / "BuildDrive/scratch"
        directory = tempfile.TemporaryDirectory(dir=scratch if scratch.is_dir() else None)
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.output = self.root / "review"
        self.env = dict(os.environ, SIGNALBOX_WORKER_ARENA=str(self.root),
                        SIGNALBOX_WORKER_SCRATCH=str(self.root),
                        PATH=f"{self.root}:{os.environ['PATH']}")
        app = self.root / APP
        app.parent.mkdir(parents=True)
        app.write_text("""#!/bin/bash
set -eu
if [[ $1 == --review-plan ]]; then
  for kind in service settings service; do
    i=$((${i:-0}+1))
    printf '%s-%s\\tidle\\tIdle\\t%s\\t--%s-fixture\\t%s\\t-\\tLabel\\tShows\\n' "$kind" "$i" "$kind" "$kind" "$i"
  done
  exit
fi
echo "$*" >&3
if [[ "$*" == *--state* ]]; then echo '{}' >&4; fi
""")
        app.chmod(0o755)
        sizes = self.root / "sips"
        sizes.write_text("""#!/bin/bash
echo pixelWidth: 580
echo pixelHeight: 480
""")
        sizes.chmod(0o755)

    def export(self, *args):
        return subprocess.run([EXPORT, "--built", *args, self.output], env=self.env,
                              capture_output=True, text=True)

    def check_set(self, stems):
        plan = (self.output / "plan.tsv").read_text().splitlines()
        self.assertEqual([row.split("\t")[0] for row in plan], stems)
        self.assertEqual(len(list(self.output.rglob("*.png"))), 6 * len(stems))
        for stem in stems:
            for appearance in ("light", "dark"):
                self.assertTrue((self.output / f"{stem}-{appearance}.json").is_file())
                self.assertIn(f"--language en --appearance {appearance}",
                              (self.output / f"{stem}-{appearance}.png").read_text())
            for locale in ("es", "de", "fr", "ja"):
                image = self.output / "locales" / locale / f"{stem}-light.png"
                self.assertIn(f"--language {locale} --appearance light", image.read_text())

    def test_default(self):
        self.export().check_returncode()
        self.check_set(["service-1", "settings-2", "service-3"])
        self.assertNotEqual(self.export("--kinds", "service").returncode, 0)

    def test_partial(self):
        self.export("--kinds", "service").check_returncode()
        self.check_set(["service-1", "service-3"])
        for index in ("INDEX.md", "index.html"):
            content = (self.output / index).read_text()
            self.assertIn("partial review", content)
            self.assertNotIn("settings-2", content)

    def test_union_in_plan_order(self):
        self.export("--kinds", "settings,service").check_returncode()
        self.check_set(["service-1", "settings-2", "service-3"])

    def test_bad_selection_never_renders(self):
        for kinds in ("", "service,", "service,typo"):
            self.assertEqual(self.export("--kinds", kinds).returncode, 2)
            self.assertFalse(list(self.output.rglob("*.png")))


if __name__ == "__main__":
    unittest.main()
