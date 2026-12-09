from pathlib import Path
import subprocess
import tempfile
import unittest
import sys

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "release-notes.py"

class ReleaseNotes(unittest.TestCase):
    def test_initial_upgrade_and_validation(self):
        with tempfile.TemporaryDirectory() as folder:
            cwd = Path(folder)
            def git(*args):
                return subprocess.check_output(['git',*args], cwd=cwd, text=True).strip()
            git('init','-q')
            git('config','commit.gpgsign','false')
            git('config','tag.gpgsign','false')
            git('config','user.name','Release test')
            git('config','user.email','test@example.com')
            git('commit','--allow-empty','-qm','Initial [setup] <script>')
            git('tag','v0.1.0')
            def run(tag, *extra):
                return subprocess.run([sys.executable,str(SCRIPT),tag,'--repo','owner/repo','--output','notes.md',*extra],cwd=cwd,capture_output=True,text=True)
            self.assertEqual(run('v0.1.0').returncode,0)
            initial=(cwd/'notes.md').read_text()
            self.assertIn('Initial release.',initial)
            self.assertNotIn('## Requirements',initial)
            self.assertNotIn('NotProton 1.3.0',initial)
            self.assertIn(r'Initial \[setup\] \<script\>',initial)
            git('commit','--allow-empty','-qm','Add *feature* $(literal)')
            git('tag','v0.1.1')
            self.assertEqual(run('v0.1.1').returncode,0)
            upgrade=(cwd/'notes.md').read_text()
            self.assertNotIn('Initial',upgrade)
            self.assertNotIn('## Requirements',upgrade)
            self.assertNotIn('NotProton 1.3.0',upgrade)
            self.assertIn(r'Add \*feature\* $\(literal\)',upgrade)
            self.assertNotIn('/compare/',upgrade)
            self.assertNotIn('Full changelog',upgrade)
            self.assertEqual(run('v0.1.2','--ref','HEAD').returncode,0)
            self.assertNotEqual(run('v01.1.0').returncode,0)
            self.assertNotEqual(run('v1.0.0-rc1').returncode,0)
            invalid=subprocess.run([sys.executable,str(SCRIPT),'v0.1.0','--repo','../repo','--output','notes.md'],cwd=cwd,capture_output=True)
            self.assertNotEqual(invalid.returncode,0)

if __name__ == '__main__':
    unittest.main()
