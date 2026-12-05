import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location(
    "check_wiki", Path(__file__).resolve().parents[1] / "scripts/check-wiki.py"
)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class WikiContentTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.pages = self.root / "hosts/mireo/wiki-pages"
        self.pages.mkdir(parents=True)
        self.write("start", "====== Start ======\n[[:nested:page|Page]]\n")
        self.write("sidebar", "[[:start|Start]]\n")
        self.write("nested/page", "====== Page ======\n[[:start|Home]]\n")

    def write(self, name, text):
        path = self.pages / (name + ".txt")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def errors(self):
        return module.validate(self.root)[0]

    def test_valid_nested_handbook(self):
        self.assertEqual(self.errors(), [])

    def test_broken_link_and_relative_link(self):
        self.write("nested/page", "====== Page ======\n[[missing]]\n")
        self.assertTrue(any("absolute internal link" in e for e in self.errors()))
        self.assertTrue(any("missing link target" in e for e in self.errors()))

    def test_orphan(self):
        self.write("orphan", "====== Orphan ======\n")
        self.assertTrue(any("unreachable" in e for e in self.errors()))

    def test_source_reference(self):
        self.write("nested/page", "====== Page ======\nQuelle: ''absent.nix''.\n")
        self.assertTrue(any("missing source file" in e for e in self.errors()))
        (self.root / "absent.nix").touch()
        self.assertEqual(self.errors(), [])

    def test_code_balance_and_literal_links(self):
        self.write("nested/page", "====== Page ======\n<code>\n[[example]]\n</code>\n")
        self.assertEqual(self.errors(), [])
        self.write("nested/page", "====== Page ======\n<code bash>\necho test\n")
        self.assertTrue(any("unbalanced code blocks" in e for e in self.errors()))

    def translate_fixture(self):
        self.write("en/start", "====== Home ======\n[[:en:nested:page|Page]]\n")
        self.write("en/sidebar", "[[:en:start|Home]]\n")
        self.write("en/nested/page", "====== Page ======\n[[:en:start|Home]]\n")

    def test_complete_bilingual_handbook(self):
        self.translate_fixture()
        self.assertEqual(self.errors(), [])

    def test_missing_counterpart(self):
        self.translate_fixture()
        (self.pages / "en/nested/page.txt").unlink()
        self.assertTrue(any("missing translation en:nested:page" in e for e in self.errors()))

    def test_english_navigation_stays_english(self):
        self.translate_fixture()
        self.write("en/nested/page", "====== Page ======\n[[:start|Home]]\n")
        self.assertTrue(any("leaves its language" in e for e in self.errors()))

    def test_english_source_reference(self):
        self.translate_fixture()
        self.write("en/nested/page", "====== Page ======\nSource: ''absent.nix''.\n")
        self.assertTrue(any("missing source file" in e for e in self.errors()))


if __name__ == "__main__":
    unittest.main()
