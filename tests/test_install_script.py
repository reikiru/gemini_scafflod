"""Static and behavior checks for bridge/install.sh and Windows PowerShell scripts."""

import shutil
import subprocess
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
INSTALL_SH = REPO_ROOT / "bridge" / "install.sh"
INSTALL_PS1 = REPO_ROOT / "bridge" / "install.ps1"
UNINSTALL_PS1 = REPO_ROOT / "bridge" / "uninstall.ps1"
GX_CMD = REPO_ROOT / "bridge" / "gx.cmd"
GX_PS1 = REPO_ROOT / "bridge" / "gx.ps1"


class TestInstallScript(unittest.TestCase):
    def test_bash_syntax_valid(self):
        if shutil.which("bash") is None:
            self.skipTest("bash not available on this platform")
        script_bytes = INSTALL_SH.read_bytes().replace(b"\r\n", b"\n")
        res = subprocess.run(
            ["bash", "-n"],
            input=script_bytes,
            capture_output=True,
        )
        self.assertEqual(res.returncode, 0, msg=res.stderr.decode("utf-8", errors="replace"))

    def test_guards_against_sudo_and_waits_for_bootout(self):
        text = INSTALL_SH.read_text(encoding="utf-8")
        self.assertIn("EUID", text, "install.sh should guard against running as root/sudo")
        self.assertIn("launchctl enable", text, "install.sh should ensure service is enabled before bootstrap")
        self.assertIn("sleep 0.2", text, "install.sh should wait for bootout to finish before bootstrap")

    def test_windows_scripts_present_and_well_formed(self):
        self.assertTrue(INSTALL_PS1.exists(), "bridge/install.ps1 should exist")
        self.assertTrue(UNINSTALL_PS1.exists(), "bridge/uninstall.ps1 should exist")
        self.assertTrue(GX_CMD.exists(), "bridge/gx.cmd should exist")
        self.assertTrue(GX_PS1.exists(), "bridge/gx.ps1 should exist")

        install_text = INSTALL_PS1.read_text(encoding="utf-8")
        self.assertIn("Register-ScheduledTask", install_text)
        self.assertIn("icacls", install_text)
        self.assertIn("gx.cmd", install_text)

        uninstall_text = UNINSTALL_PS1.read_text(encoding="utf-8")
        self.assertIn("Unregister-ScheduledTask", uninstall_text)

        gx_cmd_text = GX_CMD.read_text(encoding="utf-8")
        self.assertIn("gx.ps1", gx_cmd_text)


if __name__ == "__main__":
    unittest.main()
