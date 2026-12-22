"""NetFusion Remote: Das Lizenzfenster des MSI zeigt die Lizenz der Software.

Läuft im Bau nach preprocess.py und prüft damit genau die Datei, die in das MSI kommt.
"""

import re
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent


def rtf_to_text(rtf):
    """Reicht für die einfache Datei hier, kein vollständiger RTF-Leser."""
    text = re.sub(r"\{\\fonttbl.*?\}\}", "", rtf, flags=re.DOTALL)

    def token(match):
        if match["hex"]:
            return bytes.fromhex(match["hex"]).decode("cp1252")
        if match["char"]:
            return match["char"]
        if match["word"]:
            return {"par": "\n", "tab": "\t"}.get(match["word"], "")
        return ""

    return re.sub(
        r"\\'(?P<hex>[0-9a-f]{2})|\\(?P<char>[\\{}])|\\(?P<word>[a-z]+)-?\d*[ \n]?|[{}\n]",
        token,
        text,
    )


class LicenseTest(unittest.TestCase):
    def setUp(self):
        rtf = (HERE / "Package" / "License.rtf").read_text(encoding="ascii")
        self.text = rtf_to_text(rtf)

    def test_full_license_is_unchanged(self):
        license_text = (HERE.parents[1] / "LICENCE").read_text(encoding="ascii")
        self.assertTrue(self.text.endswith(license_text.rstrip("\n") + "\n"))

    def test_header_names_origin_source_and_privacy(self):
        header = self.text.split("GNU AFFERO GENERAL PUBLIC LICENSE")[0]
        for part in (
            "freie Software auf Basis von RustDesk",
            "free software based on RustDesk",
            "gibt es keine Gewährleistung",
            "There is no warranty",
        ):
            self.assertEqual(header.count(part), 1, part)
        for link in (
            "https://github.com/VharianJenkins/netfusion-remote-client",
            "https://net-fusion.eu/datenschutz",
        ):
            self.assertEqual(header.count(link), 2, link)

    def test_old_privacy_policy_is_gone(self):
        for part in ("Privacy Policy", "Purslane", "rustdesk.com", "personal data"):
            self.assertNotIn(part.lower(), self.text.lower())


if __name__ == "__main__":
    unittest.main()
