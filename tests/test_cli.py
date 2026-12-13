"""The command line works without a terminal: help, version, the built-in configuration and argument errors."""

import tempfile
import unittest

from harness import VERSION, run_cli


class CommandLine(unittest.TestCase):
    def test_version(self):
        done = run_cli('--version')
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(done.stdout.strip(), f'orpheo {VERSION}')

    def test_help(self):
        done = run_cli('--help')
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn('orpheo [DIR]', done.stdout)
        self.assertIn('--version', done.stdout)

    def test_unknown_option_and_missing_folder(self):
        done = run_cli('--nope')
        self.assertEqual(done.returncode, 2)
        self.assertIn('unknown option', done.stderr)
        with tempfile.TemporaryDirectory(prefix='orpheo-cli-') as folder:
            done = run_cli(f'{folder}/missing')
            self.assertEqual(done.returncode, 2)
            self.assertIn('is not a folder', done.stderr)
        done = run_cli('a', 'b')
        self.assertEqual(done.returncode, 2)

    def test_engine_and_browser_options(self):
        done = run_cli('--help')
        self.assertIn('--engine strudel|null', done.stdout)
        self.assertIn('--browser PATH', done.stdout)
        self.assertIn('ORPHEO_BROWSER', done.stdout)
        done = run_cli('--engine', 'tidal', '.')
        self.assertEqual(done.returncode, 2)
        self.assertIn('unknown engine tidal', done.stderr)
        done = run_cli('--engine')
        self.assertEqual(done.returncode, 2)
        self.assertIn('--engine needs a value', done.stderr)
        with tempfile.TemporaryDirectory(prefix='orpheo-cli-') as folder:
            # Strudel asked for with a browser that is not there: a clear error before the terminal is touched.
            done = run_cli('--browser', f'{folder}/no-such-browser', folder)
            self.assertEqual(done.returncode, 2)
            self.assertIn('the Strudel engine needs a browser: the browser', done.stderr)
            self.assertIn('was not found', done.stderr)

    def test_print_config_and_config_option(self):
        done = run_cli('--print-config')
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertTrue(done.stdout.startswith('# Orpheo configuration.'), done.stdout[:200])
        self.assertIn('[start]\nworkspace = "mission"\nfile = "stage"\npattern = "automatic"\n', done.stdout)
        self.assertIn('[[layout]]\nid = "stage"', done.stdout)
        self.assertIn('[theme]\nground = "#', done.stdout)
        try:
            import tomllib
        except ImportError:
            tomllib = None
        if tomllib:
            # Any TOML reader reads it, not only Orpheo's.
            data = tomllib.loads(done.stdout)
            self.assertEqual(data['start']['file'], 'stage')
            self.assertEqual(len(data['theme']['signal']), 7)
            self.assertEqual({layout['level'] for layout in data['layout']}, {'workspace', 'file', 'pattern'})
        self.assertIn('--config PATH', run_cli('--help').stdout)
        with tempfile.TemporaryDirectory(prefix='orpheo-cli-') as folder:
            done = run_cli('--config', f'{folder}/none.toml', folder)
            self.assertEqual(done.returncode, 2)
            self.assertIn('does not exist', done.stderr)
        done = run_cli('--config')
        self.assertEqual(done.returncode, 2)
        self.assertIn('--config needs a value', done.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2)
