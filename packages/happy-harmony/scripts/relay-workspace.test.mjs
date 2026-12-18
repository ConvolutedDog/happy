import '../../../scripts/test-scratch.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { loadHostModules } from './host-service-check.mjs';

const load = loadHostModules(new Map([['@kit.ArkTS', { JSON, util: { json: JSON } }]]));
const {
  WorkspaceGitStatus, WorkspaceGitDiff, workspaceRelativePath, workspaceEntries, workspacePreview, workspaceGitStatus,
  workspaceGitDiffCommand, workspaceDiffRows,
} = load('service/RelayWorkspace');

test('workspace paths are relative and directory entries cannot disguise separators as filenames', () => {
  for (const path of ['..', '../secret', 'folder/../secret', '/absolute', './file', 'name/', 'a//b', 'abc\0def']) {
    assert.throws(() => workspaceRelativePath(path, false), /workspace_path_invalid/);
  }
  for (const path of ['C:outside', 'C:\\absolute', 'folder\\..\\secret', '\\\\computer\\share', 'folder/.. ']) {
    assert.throws(() => workspaceRelativePath(path, true), /workspace_path_invalid/);
  }
  assert.equal(workspaceRelativePath('.', true), '.');
  assert.equal(workspaceRelativePath('assets/my file.txt', false), 'assets/my file.txt');
  assert.equal(workspaceRelativePath('notes\\draft.txt', false), 'notes\\draft.txt');
  assert.deepEqual(workspaceEntries({ success: true, entries: [
    { name: 'readme', type: 'file', size: 12 }, { name: 'src', type: 'directory' },
    { name: 'src', type: 'directory' }, { name: '..', type: 'directory' }, { name: 'a/b', type: 'file' },
    { name: 'shortcut', type: 'other' },
  ] }, false), [
    { name: 'src', kind: 'directory', size: -1 }, { name: 'readme', kind: 'file', size: 12 },
    { name: 'shortcut', kind: 'other', size: -1 },
  ]);
  assert.throws(() => workspaceEntries({ success: false }, false), /workspace_list_failed/);
});

test('workspace previews handle empty files, UTF-8, images and unsupported binaries', () => {
  const view = (path, bytes) => workspacePreview(path, { success: true, content: Buffer.from(bytes).toString('base64') });
  assert.deepEqual(view('empty', ''), { kind: 'text', value: '' });
  assert.deepEqual(view('docs.txt', '中文 🐈\n'), { kind: 'text', value: '中文 🐈\n' });
  assert.deepEqual(view('binary', [0, 1, 255]), { kind: 'binary', value: '' });
  assert.equal(view('photo.JPG', [0xff, 0xd8, 0xff]).value, 'data:image/jpeg;base64,/9j/');
  assert.throws(() => view('large.txt', Buffer.alloc(1024 * 1024 + 1)), /workspace_file_too_large/);
  assert.throws(() => workspacePreview('corrupt', { success: true, content: 'bad!' }), /workspace_read_failed/);
});

test('Git porcelain paths round-trip through real status, including rename and newline', () => {
  const cwd = mkdtempSync(join(process.env.TMPDIR, 'workspace-git-'));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_SYSTEM: '/dev/null' };
  const git = (...args) => execFileSync('git', args, { cwd, env, encoding: 'utf8' });
  git('init', '-q', '--template=', '-b', 'fixture');
  writeFileSync(join(cwd, 'orig name.txt'), 'original\n');
  writeFileSync(join(cwd, 'tracked.txt'), 'before\n');
  git('add', '.');
  git('-c', 'user.name=Happy Test', '-c', 'user.email=test@example.invalid', 'commit', '-qm', 'Fixture');
  git('mv', 'orig name.txt', 'renamed name.txt');
  writeFileSync(join(cwd, 'tracked.txt'), 'after\n');
  writeFileSync(join(cwd, 'untracked \nname'), 'not in diff');
  const status = workspaceGitStatus(git(...WorkspaceGitStatus.split(' ').slice(1)));
  assert.equal(status.branch, 'fixture');
  assert.deepEqual(status.files.slice().sort((a, b) => a.path.localeCompare(b.path)), [
    { path: 'renamed name.txt', previous: 'orig name.txt', status: 'R.' },
    { path: 'tracked.txt', previous: '', status: '.M' },
    { path: 'untracked \nname', previous: '', status: '??' },
  ]);
  const patch = git(...WorkspaceGitDiff.split(' ').slice(1));
  assert.match(patch, /-before\n\+after/);
  assert.doesNotMatch(patch, /not in diff/);
});

test('per-file patches use literal paths, preserve renames, and work before the first commit', () => {
  const cwd = mkdtempSync(join(process.env.TMPDIR, 'workspace-file-diff-'));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_SYSTEM: '/dev/null' };
  const git = (...args) => execFileSync('git', args, { cwd, env, encoding: 'utf8' });
  const diff = (change, unborn = false) => execFileSync('/bin/sh',
    ['-c', workspaceGitDiffCommand(change, false, unborn)], { cwd, env, encoding: 'utf8' });
  git('init', '-q', '--template=', '-b', 'fixture');
  const oddName = "notes 'x' [draft]*\n.txt";
  writeFileSync(join(cwd, oddName), 'old content\n');
  writeFileSync(join(cwd, 'unrelated.txt'), 'unrelated before\n');
  git('add', '.');
  const patch = diff({ path: oddName, previous: '', status: 'A.' }, true);
  assert.match(patch, /\+old content/);
  assert.doesNotMatch(patch, /unrelated/);
  git('-c', 'user.name=Happy Test', '-c', 'user.email=test@example.invalid', 'commit', '-qm', 'Fixture');
  git('mv', '--', oddName, 'renamed [draft].txt');
  writeFileSync(join(cwd, 'unrelated.txt'), 'unrelated after\n');
  const status = workspaceGitStatus(git(...WorkspaceGitStatus.split(' ').slice(1)));
  const renamed = diff(status.files.find(change => change.previous === oddName));
  assert.match(renamed, /rename from .*notes/);
  assert.match(renamed, /rename to renamed \[draft\]\.txt/);
  assert.doesNotMatch(renamed, /unrelated/);

  assert.match(workspaceGitDiffCommand({ path: 'a/b c.txt', previous: '', status: '.M' }, true), / -- "a\/b c.txt"$/);
  assert.throws(() => workspaceGitDiffCommand({ path: 'a%env%.txt', previous: '', status: '.M' }, true),
    /workspace_git_path_unsupported/);
  assert.throws(() => workspaceGitDiffCommand({ path: '../outside', previous: '', status: '.M' }, false),
    /workspace_path_invalid/);
  assert.deepEqual(workspaceDiffRows('x\n+++ hello\n@@ line\n-a\n+b\n', false).map(row => row.kind),
    ['context', 'header', 'header', 'remove', 'add']);
  assert.deepEqual(workspaceDiffRows('abc\n\n', true).map(row => row.text), ['+abc', '+']);
});
