/// The steps from an empty file to today's tables. Each one runs once and is
/// remembered in `schema_migrations` by its number. Never change a step that
/// ran somewhere; add one.
struct Migration {
    var version: Int
    var name: String
    var sql: String

    static let all = [
        Migration(version: 1, name: "001_init.sql", sql: """
            -- Times are unix seconds (UTC). NULL means "not yet" or "unknown".

            CREATE TABLE tokens (
                id              INTEGER PRIMARY KEY,
                name            TEXT    NOT NULL UNIQUE,
                created_at      INTEGER NOT NULL,
                expires_at      INTEGER,
                last_checked_at INTEGER,
                last_status     TEXT    NOT NULL DEFAULT ''
            );

            CREATE TABLE repos (
                id                 INTEGER PRIMARY KEY,
                owner              TEXT    NOT NULL,
                name               TEXT    NOT NULL,
                token_id           INTEGER REFERENCES tokens(id) ON DELETE SET NULL,
                label              TEXT    NOT NULL DEFAULT 'mac-mini',
                drain_wait_seconds INTEGER NOT NULL DEFAULT 3600
                    CHECK (drain_wait_seconds BETWEEN 60 AND 21600),
                enabled            INTEGER NOT NULL DEFAULT 1,
                created_at         INTEGER NOT NULL,
                UNIQUE (owner, name)
            );

            CREATE TABLE settings (
                key   TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE jobs (
                id            INTEGER PRIMARY KEY,
                github_job_id INTEGER NOT NULL,
                repo_id       INTEGER NOT NULL REFERENCES repos(id) ON DELETE CASCADE,
                run_id        INTEGER NOT NULL,
                workflow      TEXT    NOT NULL DEFAULT '',
                branch        TEXT    NOT NULL DEFAULT '',
                runner_name   TEXT    NOT NULL DEFAULT '',
                vm_name       TEXT    NOT NULL DEFAULT '',
                started_at    INTEGER NOT NULL,
                finished_at   INTEGER,
                result        TEXT    NOT NULL DEFAULT '',
                UNIQUE (repo_id, github_job_id)
            );
            CREATE INDEX jobs_started_at ON jobs (started_at);
            CREATE INDEX jobs_open ON jobs (finished_at) WHERE finished_at IS NULL;

            CREATE TABLE vm_samples (
                ts              INTEGER NOT NULL,
                vm_name         TEXT    NOT NULL,
                mem_used_bytes  INTEGER NOT NULL,
                mem_limit_bytes INTEGER NOT NULL,
                cpu_percent     REAL    NOT NULL
            );
            CREATE INDEX vm_samples_ts ON vm_samples (ts);

            CREATE TABLE host_samples (
                ts              INTEGER NOT NULL,
                pressure        TEXT    NOT NULL,
                free_percent    REAL    NOT NULL,
                swap_used_bytes INTEGER NOT NULL,
                running_vms     INTEGER NOT NULL
            );
            CREATE INDEX host_samples_ts ON host_samples (ts);

            CREATE TABLE builds (
                id             INTEGER PRIMARY KEY,
                started_at     INTEGER NOT NULL,
                finished_at    INTEGER,
                status         TEXT    NOT NULL,
                runner_version TEXT    NOT NULL DEFAULT '',
                base_image     TEXT    NOT NULL DEFAULT '',
                image_id       TEXT    NOT NULL DEFAULT '',
                log            TEXT    NOT NULL DEFAULT ''
            );
            CREATE INDEX builds_started_at ON builds (started_at);

            CREATE TABLE alert_state (
                key          TEXT PRIMARY KEY,
                active       INTEGER NOT NULL DEFAULT 0,
                last_sent_at INTEGER
            );

            CREATE TABLE events (
                id      INTEGER PRIMARY KEY,
                ts      INTEGER NOT NULL,
                kind    TEXT    NOT NULL,
                message TEXT    NOT NULL
            );
            CREATE INDEX events_ts ON events (ts);

            CREATE TABLE auth (
                id            INTEGER PRIMARY KEY CHECK (id = 1),
                password_hash TEXT NOT NULL
            );

            CREATE TABLE sessions (
                token_hash TEXT PRIMARY KEY,
                csrf_token TEXT    NOT NULL,
                created_at INTEGER NOT NULL,
                expires_at INTEGER NOT NULL
            );
            CREATE INDEX sessions_expires_at ON sessions (expires_at);

            CREATE TABLE app_runs (
                id         INTEGER PRIMARY KEY,
                started_at INTEGER NOT NULL,
                ended_at   INTEGER
            );
            CREATE INDEX app_runs_started_at ON app_runs (started_at);
            """),
        Migration(version: 300, name: "300_events_kind.sql", sql: """
            -- Lets the events page filter and count by kind without a full scan.
            CREATE INDEX events_kind_ts ON events (kind, ts);
            """),
        Migration(version: 301, name: "301_jobs_finished_at.sql", sql: """
            -- Lets the live watcher read the newest finish and count the finished jobs
            -- from an index every 2 seconds, without a scan of the jobs table.
            CREATE INDEX jobs_finished_at ON jobs (finished_at);
            """),
        Migration(version: 302, name: "302_host_cpu.sql", sql: """
            -- The busy percent of the whole Mac, read with `top` in the same tick as
            -- the memory. NULL in the rows from before this column, so a chart shows
            -- a gap there and never a false 0.
            ALTER TABLE host_samples ADD COLUMN cpu_percent REAL;
            """),
        Migration(version: 303, name: "303_vm_cpu_known.sql", sql: """
            -- 1 when cpu_percent of the row is a real reading, 0 for the first reading
            -- of a VM, which has no earlier counter to compare with. NULL in the rows
            -- from before this column: there a 0 counts as no reading, since the old
            -- sampler wrote 0 for every first reading.
            ALTER TABLE vm_samples ADD COLUMN cpu_known INTEGER;
            """),
        Migration(version: 304, name: "304_drop_login.sql", sql: """
            DROP TABLE sessions;
            DROP TABLE auth;
            """),
        Migration(version: 305, name: "305_jobs_repo_finished_at.sql", sql: """
            -- Every snapshot reads the last finished jobs of each repo.
            CREATE INDEX jobs_repo_finished_at ON jobs (repo_id, finished_at);
            """),
        Migration(version: 306, name: "306_images.sql", sql: """
            -- An image is a recipe that jobs start from. Every repo has one, and a
            -- workflow can ask for another by its name. tag is what the container tool
            -- calls the built image; tags of new images hold the id, so no id is ever
            -- used twice.
            CREATE TABLE images (
                id             INTEGER PRIMARY KEY AUTOINCREMENT,
                name           TEXT    NOT NULL UNIQUE,
                base_image     TEXT    NOT NULL,
                runner_version TEXT    NOT NULL DEFAULT '',
                packages       TEXT    NOT NULL DEFAULT '[]',
                tag            TEXT    NOT NULL DEFAULT '',
                changed_at     INTEGER NOT NULL DEFAULT 0
            );

            -- A database that was in use had one image, described by settings that may
            -- never have been written. Its jobs go on with what is built.
            WITH was AS (
                SELECT coalesce((SELECT value FROM settings WHERE key = 'image.base_image'), 'mcr.microsoft.com/playwright:v1.64.1-noble') AS base,
                       coalesce((SELECT value FROM settings WHERE key = 'image.runner_version'), '') AS version,
                       coalesce((SELECT value FROM settings WHERE key = 'image.extra_apt'), '[]') AS packages,
                       coalesce((SELECT value FROM settings WHERE key = 'run.image'), 'gha-runner:latest') AS tag
            )
            INSERT INTO images (name, base_image, runner_version, packages, tag)
            SELECT CASE WHEN base LIKE '%playwright%' THEN 'playwright' WHEN base LIKE '%ubuntu%' THEN 'ubuntu' ELSE 'main' END,
                   base, version, packages, CASE WHEN tag LIKE '%:%' THEN tag ELSE tag || ':latest' END
            FROM was
            WHERE EXISTS (SELECT 1 FROM settings) OR EXISTS (SELECT 1 FROM repos) OR EXISTS (SELECT 1 FROM builds);

            INSERT INTO images (name, base_image, tag)
            SELECT 'ubuntu', 'ubuntu:24.04', 'gh-runner-image:1' WHERE NOT EXISTS (SELECT 1 FROM images);

            DELETE FROM settings WHERE key IN ('run.image', 'image.base_image', 'image.runner_version', 'image.extra_apt');

            ALTER TABLE repos ADD COLUMN image_id INTEGER REFERENCES images(id);
            UPDATE repos SET image_id = (SELECT min(id) FROM images);

            ALTER TABLE builds RENAME COLUMN image_id TO digest;
            ALTER TABLE builds ADD COLUMN image_id INTEGER REFERENCES images(id) ON DELETE CASCADE;
            UPDATE builds SET image_id = (SELECT min(id) FROM images);

            -- The name of the image a job started from. Empty in older rows.
            ALTER TABLE jobs ADD COLUMN image TEXT NOT NULL DEFAULT '';
            """),
        Migration(version: 307, name: "307_keychain.sql", sql: """
            -- The account of the item in the keychain that has the secret.
            ALTER TABLE tokens ADD COLUMN vault_key TEXT;
            ALTER TABLE tokens ADD COLUMN saved_at INTEGER NOT NULL DEFAULT 0;
            UPDATE tokens SET saved_at = created_at;
            """),
        Migration(version: 308, name: "308_phones.sql", sql: """
            -- The phones that get a message when something is wrong, and what it takes
            -- to send them one.
            CREATE TABLE phones (
                id          INTEGER PRIMARY KEY AUTOINCREMENT,
                name        TEXT    NOT NULL,
                page        TEXT    NOT NULL,
                endpoint    TEXT    NOT NULL UNIQUE,
                p256dh      TEXT    NOT NULL,
                auth        TEXT    NOT NULL,
                signing_key TEXT    NOT NULL,
                added_at    INTEGER NOT NULL
            );
            -- The messages went through ntfy before. What they are about stays.
            DELETE FROM settings WHERE key IN ('ntfy.server', 'ntfy.topic');
            UPDATE settings SET key = 'alerts.' || substr(key, length('ntfy.events.') + 1) WHERE key LIKE 'ntfy.events.%';
            """),
        Migration(version: 309, name: "309_job_usage.sql", sql: """
            -- What a job used at most. Its readings are deleted long before the job is.
            ALTER TABLE jobs ADD COLUMN mem_peak_bytes INTEGER;
            ALTER TABLE jobs ADD COLUMN mem_limit_bytes INTEGER;
            -- In percent of one core. NULL when nothing read it.
            ALTER TABLE jobs ADD COLUMN cpu_peak_percent REAL;
            -- The cores its VM had. NULL for a job from before this column.
            ALTER TABLE jobs ADD COLUMN cpus INTEGER;
            UPDATE jobs SET (mem_peak_bytes, mem_limit_bytes, cpu_peak_percent) = (
                SELECT max(mem_used_bytes), max(mem_limit_bytes),
                    max(CASE WHEN coalesce(cpu_known, cpu_percent > 0) THEN cpu_percent END)
                FROM vm_samples WHERE vm_name = jobs.vm_name AND ts BETWEEN jobs.started_at - 30 AND jobs.finished_at + 1
            ) WHERE finished_at IS NOT NULL;
            """),
        Migration(version: 310, name: "310_job_name.sql", sql: """
            -- What the workflow calls the job. Empty in older rows.
            ALTER TABLE jobs ADD COLUMN name TEXT NOT NULL DEFAULT '';
            """),
        Migration(version: 311, name: "311_accepts_public.sql", sql: """
            -- Whether the user knows that the repository is public.
            ALTER TABLE repos ADD COLUMN accepts_public INTEGER NOT NULL DEFAULT 0;
            """),
        Migration(version: 312, name: "312_approval_since.sql", sql: """
            -- Since when GitHub is known to ask before every run from outside. NULL when it does not.
            ALTER TABLE repos ADD COLUMN approval_since INTEGER;
            """),
    ]
}
