from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path
import tempfile
import unittest

loader = SourceFileLoader("inspect_target", str(Path(__file__).resolve().parents[1] / "tools/inspect-target"))
module = module_from_spec(spec_from_loader(loader.name, loader))
loader.exec_module(module)

class InspectTarget(unittest.TestCase):
    def test_os_allowlist(self):
        with tempfile.TemporaryDirectory() as dest:
            file = Path(dest) / "os-release"
            file.write_text('ID=fedora\nVERSION_ID=42\nID_LIKE="rhel centos"\nPRIVATE=LEAKME\n')
            self.assertEqual(module.os_release(file), dict(ID=["fedora"], VERSION_ID=["42"], ID_LIKE=["rhel", "centos"]))

    def test_monitors_hide_ids_and_scale_validation(self):
        values = module.display_summary('[{"width":3840,"height":2160,"scale":1.5,"refreshRate":120,"transform":0,"description":"LEAKME","serial":"LEAKME","name":"DP-1"},{"width":true,"scale":-1}]')
        self.assertEqual(values[0], dict(width=3840,height=2160,scale=1.5,refresh_hz=120,transform=0))
        self.assertIsNone(values[1]["width"])
        self.assertIsNone(values[1]["scale"])
        self.assertNotIn("LEAKME", str(values))
        self.assertIsNone(module.display_summary('garbage'))

    def test_version(self):
        self.assertEqual(module.version("quickshell 0.3.2, commit foo"), "0.3.2")
        self.assertIsNone(module.version("/secret/1.2/private"))

if __name__ == "__main__":
    unittest.main()
