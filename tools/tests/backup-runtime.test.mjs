import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmod, mkdtemp, mkdir, readFile, readdir, rm, writeFile, utimes } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, it } from 'node:test';

const script = fileURLToPath(new URL('../../infra/scripts/backup-postgres.sh', import.meta.url));

describe('isolated backup command boundary', () => {
  it('missing configured attachments fail before creating a misleading successful backup', async () => {
    await withFixture(async (fixture) => {
      const result = fixture.run({ LUMEN_FEEDBACK_ATTACHMENT_DIR: join(fixture.directory, 'missing') });
      assert.notEqual(result.status, 0);
      assert.match(result.stderr, /附件目录不存在/);
      assert.deepEqual(await readdir(fixture.backups), []);
    });
  });

  it('same-second backup conflicts preserve the previous file and credentials never enter pg_dump argv', async () => {
    await withFixture(async (fixture) => {
      assert.equal(fixture.run().status, 0);
      const target = join(fixture.backups, 'lumen-postgres-20260831T120000Z.dump');
      await writeFile(target, 'previous-backup');
      const second = fixture.run();
      assert.notEqual(second.status, 0);
      assert.equal(await readFile(target, 'utf8'), 'previous-backup');
      const argv = await readFile(join(fixture.directory, 'argv.txt'), 'utf8');
      assert.equal(argv.includes('database-credential-marker'), false);
      assert.deepEqual((await readdir(fixture.backups)).filter((name) => name.startsWith('.')), []);
    });
  });

  it('retention only prunes recognized top-level backups, preserving unrelated and nested files', async () => {
    await withFixture(async (fixture) => {
      const nested = join(fixture.backups, 'nested');
      await mkdir(nested);
      const preserve = [join(fixture.backups, 'lumen-user-notes.txt'), join(nested, 'lumen-postgres-old.dump')];
      const oldBackup = join(fixture.backups, 'lumen-postgres-old.dump');
      for (const target of [...preserve, oldBackup]) {
        await writeFile(target, 'keep');
        await utimes(target, new Date('2020-01-01'), new Date('2020-01-01'));
      }
      assert.equal(fixture.run().status, 0);
      for (const target of preserve) assert.equal(await readFile(target, 'utf8'), 'keep');
      await assert.rejects(readFile(oldBackup), { code: 'ENOENT' });
    });
  });
});

async function withFixture(run) {
  const directory = await mkdtemp(join(tmpdir(), 'lumen-backup-test-'));
  const bin = join(directory, 'bin');
  const backups = join(directory, 'backups');
  await mkdir(bin); await mkdir(backups);
  await writeFile(join(bin, 'date'), '#!/bin/sh\nprintf "%s\\n" 20260831T120000Z\n');
  await writeFile(join(bin, 'pg_dump'), '#!/bin/sh\nprintf "%s\\n" "$@" > "$TEST_ARGV_FILE"\nfor arg do\n case "$arg" in --file=*) printf "%s" dump-payload > "${arg#--file=}";; esac\ndone\n');
  await chmod(join(bin, 'date'), 0o700); await chmod(join(bin, 'pg_dump'), 0o700);
  const env = { ...process.env, PATH: `${bin}:${process.env.PATH}`, BACKUP_DIR: backups,
    DATABASE_URL: 'host=unused dbname=database-credential-marker', TEST_ARGV_FILE: join(directory, 'argv.txt'),
    LUMEN_FEEDBACK_ATTACHMENT_DIR: '', RETENTION_DAYS: '14' };
  try { await run({ directory, backups, run: (override = {}) => spawnSync('sh', [script],
    { cwd: resolve(directory), env: { ...env, ...override }, encoding: 'utf8', timeout: 10_000 }) }); }
  finally { await rm(directory, { recursive: true, force: true }); }
}
