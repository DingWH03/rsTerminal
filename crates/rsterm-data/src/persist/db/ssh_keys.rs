//! SSH key pair table CRUD.

use rusqlite::{Connection, OptionalExtension, params};

use crate::persist::types::SshKey;

pub fn list_all(conn: &Connection) -> rusqlite::Result<Vec<SshKey>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT id, name, algorithm, public_key, private_key, passphrase, encrypted, fingerprint,
               created_at, updated_at
        FROM ssh_keys
        ORDER BY name COLLATE NOCASE ASC, created_at ASC
        "#,
    )?;
    let rows = stmt.query_map([], row_to_key)?;
    let mut out = Vec::new();
    for row in rows {
        out.push(row?);
    }
    Ok(out)
}

pub fn get(conn: &Connection, id: &str) -> rusqlite::Result<Option<SshKey>> {
    conn.query_row(
        r#"
        SELECT id, name, algorithm, public_key, private_key, passphrase, encrypted, fingerprint,
               created_at, updated_at
        FROM ssh_keys WHERE id = ?1
        "#,
        params![id],
        row_to_key,
    )
    .optional()
}

pub fn upsert(conn: &Connection, key: &SshKey) -> rusqlite::Result<()> {
    conn.execute(
        r#"
        INSERT INTO ssh_keys (
            id, name, algorithm, public_key, private_key, passphrase, encrypted, fingerprint,
            created_at, updated_at
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            algorithm = excluded.algorithm,
            public_key = excluded.public_key,
            private_key = excluded.private_key,
            passphrase = excluded.passphrase,
            encrypted = excluded.encrypted,
            fingerprint = excluded.fingerprint,
            updated_at = excluded.updated_at
        "#,
        params![
            key.id,
            key.name,
            key.algorithm,
            key.public_key,
            key.private_key,
            key.passphrase,
            key.encrypted as i64,
            key.fingerprint,
            key.created_at,
            key.updated_at,
        ],
    )?;
    Ok(())
}

pub fn delete(conn: &Connection, id: &str) -> rusqlite::Result<()> {
    conn.execute("DELETE FROM ssh_keys WHERE id = ?1", params![id])?;
    Ok(())
}

pub fn count_using(conn: &Connection, id: &str) -> rusqlite::Result<i64> {
    conn.query_row(
        "SELECT COUNT(*) FROM auth_users WHERE ssh_key_id = ?1",
        params![id],
        |row| row.get(0),
    )
}

fn row_to_key(row: &rusqlite::Row<'_>) -> rusqlite::Result<SshKey> {
    Ok(SshKey {
        id: row.get(0)?,
        name: row.get(1)?,
        algorithm: row.get(2)?,
        public_key: row.get(3)?,
        private_key: row.get(4)?,
        passphrase: row.get(5)?,
        encrypted: row.get::<_, i64>(6)? != 0,
        passphrase_saved: row.get::<_, Option<String>>(5)?.is_some(),
        fingerprint: row.get(7)?,
        created_at: row.get(8)?,
        updated_at: row.get(9)?,
    })
}
