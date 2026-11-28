"""GA104 shared-core profile and optional real wizard-build integration tests.

Set GA104_BUILD_TESTS=1 to compile/stage real EFIs with local verified assets.
Fixtures are synthetic and do not establish hardware compatibility.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

from make_profile import parse_profile

ROOT = Path(__file__).resolve().parents[1]


def report_fixture() -> str:
    config = [0] * 64
    config[0], config[1], config[2] = 0x249C10DE, 0x00100002, 0x030200A1
    config[4], config[11], config[13] = 0xD0000000, 0x22E117AA, 0x40
    config[0x40 // 4] = 0x00034801  # PM v3 -> PCIe at 0x48
    config[0x48 // 4] = 0x00020010  # PCIe endpoint v2
    config[0x4C // 4] = 0x10000000  # FLR support
    dump = "\n".join(f"config[{i * 4:02x}]=" + " ".join(f"{v:08x}" for v in config[i:i + 4]) for i in range(0, 64, 4))
    return (
        "GOP PCI parent: status=0 id=0x46888086 subsystem=0x22e117aa bdf=0:0:2.0\n"
        "target BDF=0:3:0.0 checks=1 pm=0x40 pcie=0x48 msi=0x0 msix=0x0\n"
        + dump + "\nbar0 latched: base=0xd0000000 size=0x1000000\n"
        "CHECK stage=decode-enable status=0\n"
        "PROM sha256=" + "ab" * 32 + "\n"
        "FWSEC descriptor: image_off=0x100 image_size=0x200 ret=0\n"
        "preflight pins for profile transcription: chip=0xb74000a1 gfw_plm=0x8b8f gfw_boot=0x3ff gfw_cpuctl=0x10 wpr2_hi=0x0 feat_plm=0xffffff8f memory=0x4000 ss0=0x61014100 ss1=0x6\n"
        "FINAL status=0 stage=cold-after-decode attempted=0 driver_release=0 clean=1\n"
    )


class Ga104WorkflowTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.report = Path(self.temp.name) / "REPORT.TXT"
        self.report.write_text(report_fixture(), encoding="utf-8")

    def test_machine_values(self):
        profile = parse_profile(self.report, "GA104")
        self.assertEqual(profile["board"]["bdf"]["bus"], 3)
        self.assertEqual(profile["igpu"]["id"], "0x46888086")
        self.assertEqual(profile["config_pin"], {"offset": 0x48, "value": "0x20010"})
        self.assertEqual(profile["cold_pins"]["memory"], "0x4000")
        self.assertEqual(profile["cold_pins"]["ss1"], "0x6")
        self.assertFalse(profile["hardware_validated"])

    def test_reported_selectors_are_not_rewritten(self):
        text = report_fixture().replace("ss0=0x61014100 ss1=0x6", "ss0=0x1434040 ss1=0x7")
        self.report.write_text(text, encoding="utf-8")
        profile = parse_profile(self.report, "GA104")
        self.assertEqual(profile["cold_pins"]["ss0"], "0x1434040")
        self.assertEqual(profile["cold_pins"]["ss1"], "0x7")

    @unittest.skipUnless(os.environ.get("GA104_BUILD_TESTS") == "1", "real EFI integration opt-in")
    def test_real_reported_selector_wizard_build(self):
        text = report_fixture().replace("ss0=0x61014100 ss1=0x6", "ss0=0x1434040 ss1=0x7")
        self.report.write_text(text, encoding="utf-8")
        self.test_real_wizard_build()

    def test_refusals(self):
        cases = [
            ("249c10de", "46888086"), ("22e117aa", "ffffffff"),
            ("status=0 stage=cold-after-decode", "status=0x1 stage=cold-after-decode"),
            ("00100002", "00100006"), ("chip=0xb74000a1", "chip=0xffffffff"),
            ("ss0=0x61014100", "ss0=0x88888888"), ("ss1=0x6", "ss1=0x16"),
            ("gfw_boot=0x3ff", "gfw_boot=0x0"), ("size=0x1000000", "size=0x800000"),
            ("00020010", "00024010"), ("FWSEC descriptor:", "no descriptor:"),
            ("config[f0]=00000000 00000000 00000000 00000000", ""),
            ("id=0x46888086", "id=0x249c10de"),
        ]
        for old, new in cases:
            with self.subTest(old=old, new=new):
                self.report.write_text(report_fixture().replace(old, new), encoding="utf-8")
                with self.assertRaises(ValueError):
                    parse_profile(self.report, "GA104")

    def test_adaptive_pci_and_subsystem(self):
        for pci, subsystem in (("24dc10de", "3a5817aa"), ("248410de", "12341043")):
            with self.subTest(pci=pci, subsystem=subsystem):
                self.report.write_text(report_fixture().replace("249c10de", pci).replace("22e117aa", subsystem), encoding="utf-8")
                profile = parse_profile(self.report, "GA104")
                self.assertEqual(profile["board"]["id"], "0x" + pci)
                self.assertEqual(profile["board"]["subsystem"], "0x" + subsystem)
                self.assertEqual(profile["igpu"]["subsystem"], "0x" + subsystem)
                with self.assertRaisesRegex(ValueError, "requires --gpu-family GA104"):
                    parse_profile(self.report)

    @unittest.skipUnless(os.environ.get("GA104_BUILD_TESTS") == "1", "real EFI integration opt-in")
    def test_real_adaptive_wizard_build(self):
        self.report.write_text(report_fixture().replace("249c10de", "24dc10de").replace("22e117aa", "3a5817aa"), encoding="utf-8")
        self.test_real_wizard_build()

    def test_ambiguous_display_and_target(self):
        for extra in (
            "GOP PCI parent: status=0 id=0x249c10de subsystem=0x22e117aa bdf=0:3:0.0\n",
            "target BDF=0:4:0.0 checks=1\n",
        ):
            self.report.write_text(report_fixture() + extra, encoding="utf-8")
            with self.assertRaises(ValueError):
                parse_profile(self.report, "GA104")

    def test_discovery_and_wrong_family_rejected(self):
        with self.assertRaises(ValueError):
            parse_profile(self.report)
        self.report.write_text("GA104 preflight complete=1; observational only, unlock not authorized\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "rerun wizard option 3"):
            parse_profile(self.report, "GA104")

    @unittest.skipUnless(os.environ.get("GA104_BUILD_TESTS") == "1", "real EFI integration opt-in")
    def test_real_wizard_build(self):
        cmd = ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
               str(ROOT / "tools/new-machine-wizard.ps1"), "-GpuFamily", "GA104",
               "-Mode", "Step2Finalize", "-ReportPath", str(self.report),
               "-Python", sys.executable, "-SkipConfigureHoldPrompt"]
        result = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        match = re.search(r"Step 2 complete. Final stage: (.+)", result.stdout)
        self.assertIsNotNone(match, result.stdout)
        stage = Path(match.group(1).strip())
        self.assertTrue((stage / "EFI/BOOT/BOOTX64.EFI").is_file())
        manifest = json.loads((stage / "WINDOWS-AFTER-BOOT/experimental-build-manifest.json").read_text(encoding="utf-8-sig"))
        self.assertEqual(manifest["GpuFamily"], "GA104")
        self.assertEqual(manifest["DeviceMemorySize"], "0x4000")
        self.assertTrue(manifest["CanArm"])
        defines = manifest["Defines"]
        expected_profile = parse_profile(self.report, "GA104")
        self.assertEqual(manifest["TargetPci"], expected_profile["board"]["id"][2:].upper())
        self.assertEqual(manifest["Subsystem"], expected_profile["board"]["subsystem"][2:].upper())
        self.assertIn("-DGU_BOARD_ID=" + expected_profile["board"]["id"] + "U", defines)
        self.assertIn("-DGU_BOARD_SUBSYSTEM=" + expected_profile["board"]["subsystem"] + "U", defines)
        self.assertNotIn("-DGU_DISCOVER_NVIDIA", defines)
        for expected in ("-DGU_GPU_BUS=3U", "-DGU_IGPU_ID=0x46888086U",
                         "-DGU_EXPECTED_CONFIG_CAP_OFFSET=72",
                         "-DGU_EXPECTED_CHIP=0xb74000a1u"):
            self.assertIn(expected, defines)
        import hashlib
        post = stage / "WINDOWS-AFTER-BOOT"
        actual_profile = json.loads((post / "machine-profile.json").read_text(encoding="utf-8-sig"))
        # PowerShell resolves Windows 8.3 paths to their long spelling.
        self.assertTrue(Path(actual_profile["report_path"]).samefile(self.report))
        self.assertEqual({k: v for k, v in actual_profile.items() if k != "report_path"},
                 {k: v for k, v in expected_profile.items() if k != "report_path"})
        self.assertEqual((post / "source-report.txt").read_bytes(), self.report.read_bytes())
        self.assertEqual(manifest["ProfileSha256"].lower(), hashlib.sha256((post / "machine-profile.json").read_bytes()).hexdigest())
        self.assertEqual(manifest["EfiSha256"].lower(), hashlib.sha256((stage / "EFI/BOOT/BOOTX64.EFI").read_bytes()).hexdigest())
        probe_manifest = json.loads((post / "probe-build-manifest.json").read_text(encoding="utf-8-sig"))
        for built in (manifest, probe_manifest):
            for selector in ("ss0", "ss1"):
                self.assertIn("-DGU_EXPECTED_ENTRY_" + selector.upper() + "=" + expected_profile["cold_pins"][selector] + "U", built["Defines"])
        for asset in json.loads((ROOT / "unlock/assets.json").read_text()):
            path = stage / "GA104-UNLOCK/ASSETS" / asset["Name"]
            self.assertEqual(path.stat().st_size, asset["Bytes"])
            self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), asset["Sha256"])
        print(f"Real GA104 wizard package verified: {stage}")


if __name__ == "__main__":
    unittest.main()