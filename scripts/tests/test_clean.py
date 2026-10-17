"""Cleanup must retain tracked inputs, runtime state and external files."""
import contextlib
import io
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest

CLEAN = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'clean'))


class CleanupTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)

    def file(self, path):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text('fixture')
        return target

    def test_only_disposable_output_is_selected(self):
        log = self.file('artifacts/ios/old.log')
        legacy_project = self.file('ReloUISmoke.xcodeproj/project.pbxproj').parent
        test_db = self.file('artifacts/chat/native-tests.sqlite3')
        test_wal = self.file('artifacts/chat/native-tests.sqlite3-wal')
        for path in (
            'artifacts/chat/conversations.sqlite3', 'artifacts/chat/conversations.sqlite3-wal',
            'artifacts/chat/evaluation.sqlite3', 'artifacts/chat/evaluation.json',
            'artifacts/rust/server/relo', 'artifacts/motion/host/library.a',
            'artifacts/chat/relo-chat-validate', 'artifacts/shadcn-source.tar.gz',
            'artifacts/upstream-parts.json', 'artifacts/ios/DerivedData/build.log',
            'ios/ReloUIApple.xcodeproj/project.pbxproj', 'backend/.env.openai', 'backend/.venv/pyvenv.cfg', '.android-dev/sdk/tool',
        ):
            self.file(path)
        self.assertEqual({log, test_db, test_wal, legacy_project}, set(CLEAN['candidates'](self.root, set())))

    def test_tracked_files_and_state_protect_containing_directories(self):
        tracked = self.file('artifacts/ios/captured.xcresult/input.json')
        self.file('artifacts/ios/unknown.xcresult/history.sqlite3')
        self.file('artifacts/ios/venv.xcresult/pyvenv.cfg')
        self.file('artifacts/ios/tracked.log')
        paths = CLEAN['candidates'](self.root, {tracked.relative_to(self.root), Path('artifacts/ios/tracked.log')})
        self.assertEqual([], paths)

    def test_symlinks_are_never_followed(self):
        outside = self.file('outside/keep.log')
        (self.root / 'artifacts').mkdir()
        (self.root / 'artifacts/ios').symlink_to(outside.parent, target_is_directory=True)
        self.assertEqual([], CLEAN['candidates'](self.root, set()))
        (self.root / 'artifacts/ios').unlink()
        (self.root / 'artifacts/link.log').symlink_to(outside)
        self.assertEqual([], CLEAN['candidates'](self.root, set()))
        self.assertTrue(outside.exists())

    def test_symlinked_artifact_root_is_rejected(self):
        (self.root / 'outside').mkdir()
        (self.root / 'artifacts').symlink_to(self.root / 'outside', target_is_directory=True)
        with self.assertRaises(ValueError):
            CLEAN['candidates'](self.root, set())

    def test_default_is_dry_run_and_apply_removes_only_selected_paths(self):
        subprocess.run(['git', 'init', '-q', str(self.root)], check=True)
        log = self.file('artifacts/old.log')
        state = self.file('artifacts/chat/conversations.sqlite3')
        with contextlib.redirect_stdout(io.StringIO()):
            CLEAN['clean'](self.root)
            self.assertTrue(log.exists())
            CLEAN['clean'](self.root, apply=True)
        self.assertFalse(log.exists())
        self.assertTrue(state.exists())
