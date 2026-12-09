#!/usr/bin/env python3
"""No-vault regression tests; all session values and bw commands are fixtures."""
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
TOKEN = 'FixtureSessionKey1234567890+/=='


class SessionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='dotfiles-bw-test-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.backend = ROOT/'private_dot_local/share/dotfiles/bw-session/executable_session'
        self.state = self.root/'state/session.json'
        self.bin = self.root/'bin'
        self.bin.mkdir()
        fake = self.bin/'bw'
        fake.write_text('''#!/bin/sh
printf '%s\\n' "$*" >> "$DOTFILES_BW_TEST_LOG"
case "$*" in
 'login --check') exit 0;;
 'unlock --raw') printf '%s\\n' "$DOTFILES_BW_TEST_KEY";;
 'unlock --check') test "$BW_SESSION" = "$DOTFILES_BW_TEST_KEY";;
 'lock') exit "${DOTFILES_BW_TEST_LOCK_EXIT:-0}";;
 *) exit 2;;
esac
''')
        fake.chmod(0o700)
        self.env = {k:v for k,v in os.environ.items() if not k.startswith(('BW_','BWS_','DOTFILES_BW_'))}
        self.env.update(PATH=str(self.bin)+os.pathsep+os.environ['PATH'],
            DOTFILES_BW_TEST_KEY=TOKEN, DOTFILES_BW_TEST_LOG=str(self.root/'calls'),
            DOTFILES_BW_SESSION_FILE=str(self.state))
        fragments = [ROOT/'.chezmoitemplates/bitwarden-cli-functions',
            ROOT/'dot_config/fish/functions/unlock-bw.fish',ROOT/'dot_config/fish/functions/lock-bw.fish',
            ROOT/'dot_config/fish/conf.d/81-bitwarden.fish']
        self.fragments = {}
        for source in fragments:
            dest=self.root/source.name
            dest.write_text(source.read_text().replace('$HOME/.local/share/dotfiles/bw-session/session',str(self.backend)))
            self.fragments[source.name]=dest

    def helper(self, action, value=None):
        return subprocess.run([str(self.backend),action],input=value,text=True,capture_output=True,env=self.env,timeout=10)

    def shell(self, name, command, *, env=None):
        binary=shutil.which(name)
        if not binary:self.skipTest(name+' is unavailable')
        if name=='fish':
            sources='; '.join('source '+str(self.fragments[n]) for n in ('unlock-bw.fish','lock-bw.fish','81-bitwarden.fish'))
            args=[binary,'--no-config','--private','-c',sources+'; '+command]
        else:
            args=[binary,*(['--noprofile','--norc'] if name=='bash' else ['-f']),'-c',
                  '. '+str(self.fragments['bitwarden-cli-functions'])+'; '+command]
        return subprocess.run(args,text=True,capture_output=True,env=env or self.env,timeout=15)

    def test_missing_state_is_offline_and_empty(self):
        p=self.helper('read');self.assertEqual(p.returncode,3);self.assertEqual(p.stdout,'')
        self.assertFalse(self.state.parent.exists())

    def test_atomic_write_private_permissions_and_clear(self):
        self.assertEqual(self.helper('write',TOKEN+'\n').returncode,0)
        self.assertEqual(json.loads(self.state.read_text()),{'BW_SESSION':TOKEN})
        self.assertEqual(stat.S_IMODE(self.state.stat().st_mode),0o600)
        self.assertEqual(stat.S_IMODE(self.state.parent.stat().st_mode),0o700)
        self.assertEqual(self.helper('read').stdout.strip(),TOKEN)
        self.assertEqual(self.helper('clear').returncode,0)
        self.assertEqual(self.state.read_text(),'{}\n')
        self.assertEqual(self.helper('read').returncode,3)
        self.assertEqual(list(self.state.parent.glob('.session.*')),[])

    def test_corrupt_and_insecure_state_is_not_imported(self):
        self.helper('write',TOKEN+'\n')
        for payload in ('{"BW_SESSION":"$(touch ignored)"}', '{"BW_SESSION":"ok"}\nmalformed',
                        '{"BW_SESSION":"ok","extra":1}', 'x'*9000):
            self.state.write_text(payload)
            self.assertNotEqual(self.helper('read').returncode,0)
        self.state.write_text('{"BW_SESSION":"ok"}\n');self.state.chmod(0o644)
        self.assertNotEqual(self.helper('read').returncode,0)
        self.state.chmod(0o600);self.state.parent.chmod(0o755)
        self.assertNotEqual(self.helper('read').returncode,0)

    def test_symlink_is_rejected_without_touching_target(self):
        self.state.parent.mkdir(mode=0o700)
        other=self.root/'other';other.write_text('untouched');self.state.symlink_to(other)
        for action in ('read','write','clear'):
            self.assertNotEqual(self.helper(action,TOKEN+'\n' if action=='write' else None).returncode,0)
        self.assertEqual(other.read_text(),'untouched')

    def test_shared_nonsticky_ancestor_is_rejected_for_read_write_and_clear(self):
        shared=self.root/'shared';shared.mkdir(mode=0o777);shared.chmod(0o777)
        private=shared/'private';private.mkdir(mode=0o700)
        session=private/'session.json'
        document=json.dumps({'BW_SESSION':TOKEN},separators=(',',':'))+'\n'
        session.write_text(document);session.chmod(0o600)
        self.env['DOTFILES_BW_SESSION_FILE']=str(session)
        for action in ('read','write','clear'):
            value=TOKEN+'\n' if action=='write' else None
            p=self.helper(action,value)
            self.assertNotEqual(p.returncode,0)
            self.assertIn('ancestry',p.stderr)
            self.assertEqual(session.read_text(),document)
        session.unlink();os.mkfifo(session,0o600)
        p=self.helper('read')
        self.assertNotEqual(p.returncode,0)
        self.assertIn('ancestry',p.stderr)

    def test_untrusted_alias_is_rejected_but_protected_alias_is_anchored(self):
        private=self.root/'private';private.mkdir(mode=0o700)
        shared=self.root/'shared';shared.mkdir(mode=0o777);shared.chmod(0o777)
        (shared/'alias').symlink_to(private,target_is_directory=True)
        self.env['DOTFILES_BW_SESSION_FILE']=str(shared/'alias/session.json')
        self.assertNotEqual(self.helper('write',TOKEN+'\n').returncode,0)
        self.assertFalse((private/'session.json').exists())
        # An alias under a trusted owner-only parent is stable against other UIDs.
        (self.root/'protected-alias').symlink_to(private,target_is_directory=True)
        self.env['DOTFILES_BW_SESSION_FILE']=str(self.root/'protected-alias/session.json')
        self.assertEqual(self.helper('write',TOKEN+'\n').returncode,0)
        self.assertEqual(self.helper('read').stdout.strip(),TOKEN)

    def test_private_state_below_root_sticky_tmp_is_usable(self):
        with tempfile.TemporaryDirectory(prefix='dotfiles-bw-sticky-',dir='/tmp') as directory:
            self.env['DOTFILES_BW_SESSION_FILE']=str(Path(directory)/'state/session.json')
            self.assertEqual(self.helper('write',TOKEN+'\n').returncode,0)
            self.assertEqual(self.helper('read').stdout.strip(),TOKEN)

    def test_invalid_write_preserves_previous_session(self):
        self.helper('write',TOKEN+'\n')
        for value in ('','bad secret\n','$(injection)\n','x'*5000+'\n'):
            self.assertNotEqual(self.helper('write',value).returncode,0)
            self.assertEqual(self.helper('read').stdout.strip(),TOKEN)

    def test_local_unlock_does_not_create_state(self):
        for name in ('bash','zsh','fish'):
            with self.subTest(name=name):
                p=self.shell(name,'unlock-bw')
                self.assertEqual(p.returncode,0,p.stderr);self.assertEqual(p.stdout,'')
                self.assertFalse(self.state.exists())

    def test_each_global_spelling_and_fresh_shell_import(self):
        for name in ('bash','zsh','fish'):
            for option in ('-g','--global','global'):
                with self.subTest(name=name,option=option):
                    p=self.shell(name,'unlock-bw '+option)
                    self.assertEqual(p.returncode,0,p.stderr);self.assertEqual(p.stdout,'')
                    self.assertEqual(json.loads(self.state.read_text()),{'BW_SESSION':TOKEN})
                    probe='test "$BW_SESSION" = "$DOTFILES_BW_TEST_KEY"'
                    p=self.shell(name,probe)
                    self.assertEqual(p.returncode,0,p.stderr)
                    self.assertEqual(p.stdout,'')
                    self.helper('clear')

    def test_valid_local_session_can_be_promoted_to_global(self):
        env={**self.env,'BW_SESSION':TOKEN}
        for name in ('bash','zsh','fish'):
            p=self.shell(name,'unlock-bw --global',env=env)
            self.assertEqual(p.returncode,0,p.stderr)
            self.assertEqual(self.helper('read').stdout.strip(),TOKEN)
            self.helper('clear')
        self.assertNotIn('unlock --raw',(self.root/'calls').read_text())

    def test_lock_clears_state_and_reports_cli_failure(self):
        for name in ('bash','zsh','fish'):
            for code in (0,7):
                self.helper('write',TOKEN+'\n')
                env={**self.env,'DOTFILES_BW_TEST_LOCK_EXIT':str(code),'BW_SESSION':TOKEN}
                if name=='fish':
                    probe=('lock-bw; set -l bw_test_rc $status; '
                           'test -z "$BW_SESSION"; set -l bw_test_clear $status; '
                           'printf "%s %s\n" $bw_test_rc $bw_test_clear')
                else:
                    probe=('lock-bw; bw_test_rc=$?; '
                           'test -z "${BW_SESSION:-}"; bw_test_clear=$?; '
                           'printf "%s %s\n" "$bw_test_rc" "$bw_test_clear"')
                p=self.shell(name,probe,env=env)
                self.assertEqual(p.returncode,0,p.stderr)
                actual_code,clear_status=map(int,p.stdout.split())
                self.assertEqual(actual_code,code,p.stderr)
                self.assertEqual(clear_status,0,'lock-bw retained BW_SESSION in '+name)
                self.assertEqual(self.state.read_text(),'{}\n')

    def test_invalid_args_do_not_unlock_or_persist(self):
        for name in ('bash','zsh','fish'):
            for args in ('--bogus','--global extra'):
                p=self.shell(name,'unlock-bw '+args)
                self.assertEqual(p.returncode,2,p.stderr)
                self.assertFalse(self.state.exists())
        self.assertFalse((self.root/'calls').exists())

    def test_startup_does_not_change_path_or_query_cli(self):
        for name in ('bash','zsh','fish'):
            p=self.shell(name,'command -v bw')
            self.assertEqual(p.returncode,0,p.stderr)
            self.assertEqual(p.stdout.strip(),str(self.bin/'bw'))
        self.assertFalse((self.root/'calls').exists())

    def test_tracing_refuses_unlock_without_exposing_key(self):
        for name in ('bash','zsh'):
            p=self.shell(name,'set -x; unlock-bw --global')
            self.assertNotEqual(p.returncode,0)
            self.assertNotIn(TOKEN,p.stdout+p.stderr)
        p=self.shell('fish','set -g fish_trace 1; unlock-bw --global')
        self.assertNotEqual(p.returncode,0)
        self.assertNotIn(TOKEN,p.stdout+p.stderr)

if __name__=='__main__':unittest.main(verbosity=2)
