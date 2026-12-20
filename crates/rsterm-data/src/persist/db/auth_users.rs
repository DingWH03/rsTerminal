//! Auth users (SSH identities) table CRUD.

use rusqlite::{Connection, OptionalExtension, params};

use crate::persist::types::{AuthUser, LegacyAuthUserKey};

fn now_secs() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

pub fn list_all(conn: &Connection) -> rusqlite::Result<Vec<AuthUser>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT id, name, username, password, ssh_key_id
        FROM auth_users
        ORDER BY name COLLATE NOCASE ASC
        "#,
    )?;
    let rows = stmt.query_map([], row_to_user)?;
    let mut out = Vec::new();
    for row in rows {
        out.push(row?);
    }
    Ok(out)
}

pub fn get(conn: &Connection, id: &str) -> rusqlite::Result<Option<AuthUser>> {
    conn.query_row(
        r#"
        SELECT id, name, username, password, ssh_key_id
        FROM auth_users WHERE id = ?1
        "#,
        params![id],
        row_to_user,
    )
    .optional()
}

pub fn upsert(conn: &Connection, user: &AuthUser) -> rusqlite::Result<()> {
    let now = now_secs();
    // Keep the legacy auth_method column populated for older readers; the new
    // logic only uses password + ssh_key_id.
    let legacy_method = if user.ssh_key_id.is_some() {
        "private_key"
    } else {
        "password"
    };
    conn.execute(
        r#"
        INSERT INTO auth_users (
            id, name, username, auth_method, password, private_key, key_passphrase,
            ssh_key_id, created_at, updated_at
        ) VALUES (?1, ?2, ?3, ?4, ?5, NULL, NULL, ?6, ?7, ?8)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            username = excluded.username,
            auth_method = excluded.auth_method,
            password = excluded.password,
            private_key = NULL,
            key_passphrase = NULL,
            ssh_key_id = excluded.ssh_key_id,
            updated_at = excluded.updated_at
        "#,
        params![
            user.id,
            user.name,
            user.username,
            legacy_method,
            user.password,
            user.ssh_key_id,
            now,
            now,
        ],
    )?;
    Ok(())
}

pub fn delete(conn: &Connection, id: &str) -> rusqlite::Result<()> {
    conn.execute("DELETE FROM auth_users WHERE id = ?1", params![id])?;
    Ok(())
}

/// Old auth users that still carry an inline private key instead of a key FK.
pub fn list_legacy_keys(conn: &Connection) -> rusqlite::Result<Vec<LegacyAuthUserKey>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT id, name, private_key, key_passphrase
        FROM auth_users
        WHERE ssh_key_id IS NULL
          AND private_key IS NOT NULL
          AND TRIM(private_key) <> ''
        "#,
    )?;
    let rows = stmt.query_map([], |row| {
        Ok(LegacyAuthUserKey {
            user_id: row.get(0)?,
            user_name: row.get(1)?,
            private_key: row.get(2)?,
            key_passphrase: row.get(3)?,
        })
    })?;
    let mut out = Vec::new();
    for row in rows {
        out.push(row?);
    }
    Ok(out)
}

pub fn link_legacy_key(conn: &Connection, user_id: &str, ssh_key_id: &str) -> rusqlite::Result<()> {
    conn.execute(
        r#"
        UPDATE auth_users
        SET ssh_key_id = ?1,
            private_key = NULL,
            key_passphrase = NULL,
            auth_method = CASE
                WHEN password IS NOT NULL AND TRIM(password) <> '' THEN 'password'
                ELSE 'private_key'
            END,
            updated_at = ?2
        WHERE id = ?3
        "#,
        params![ssh_key_id, now_secs(), user_id],
    )?;
    Ok(())
}

fn row_to_user(row: &rusqlite::Row<'_>) -> rusqlite::Result<AuthUser> {
    Ok(AuthUser {
        id: row.get(0)?,
        name: row.get(1)?,
        username: row.get(2)?,
        password: row.get(3)?,
        ssh_key_id: row.get(4)?,
    })
}
