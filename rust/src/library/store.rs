use crate::api::library_api::{
    LibraryChange, LibraryDocument, LibraryGroup, LibraryPlace, LibraryState, LibraryText,
};
use crate::error::DocError;
use rusqlite::{params, Connection, ErrorCode, OpenFlags, OptionalExtension, Row, Transaction};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, LazyLock, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS documents (
    id TEXT PRIMARY KEY,
    position INTEGER NOT NULL,
    group_id TEXT,
    number INTEGER,
    name TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    json TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS documents_position ON documents (position);
CREATE TABLE IF NOT EXISTS texts (
    document_id TEXT NOT NULL,
    page_id TEXT NOT NULL,
    full_text TEXT NOT NULL,
    json TEXT NOT NULL,
    PRIMARY KEY (document_id, page_id)
);
CREATE TABLE IF NOT EXISTS groups (
    id TEXT PRIMARY KEY,
    position INTEGER NOT NULL,
    json TEXT NOT NULL
);
";

/// In `meta`: "ready" once complete, "restored" while newer documents may be missing.
const STATE: &str = "state";

type Shared = Arc<Mutex<Connection>>;

static OPEN: LazyLock<Mutex<HashMap<PathBuf, Shared>>> = LazyLock::new(Default::default);

/// A panic in one call must not make the library unusable: SQLite undoes what was not finished.
fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

fn failed(error: impl std::fmt::Display) -> DocError {
    DocError::IoError(format!("Pustaka: {error}"))
}

fn is_damage(error: &rusqlite::Error) -> bool {
    matches!(
        error.sqlite_error_code(),
        Some(ErrorCode::DatabaseCorrupt | ErrorCode::NotADatabase)
    )
}

fn beside(path: &Path, ending: &str) -> PathBuf {
    let mut name = path.as_os_str().to_owned();
    name.push(ending);
    name.into()
}

fn backup_path(path: &Path) -> PathBuf {
    path.with_extension("backup.db")
}

fn damaged_prefix(path: &Path) -> String {
    let stem = path.file_stem().unwrap_or_default().to_string_lossy();
    format!("{stem}.damaged-")
}

pub fn open(path: &str) -> Result<LibraryState, DocError> {
    let path = Path::new(path);
    let mut open = lock(&OPEN);
    if let Some(shared) = open.get(path) {
        return state_of(path, &lock(shared));
    }
    let connection = open_or_restore(path)?;
    let state = state_of(path, &connection)?;
    open.insert(path.to_owned(), Arc::new(Mutex::new(connection)));
    Ok(state)
}

fn state_of(path: &Path, connection: &Connection) -> Result<LibraryState, DocError> {
    let state: Option<String> = connection
        .query_row("SELECT value FROM meta WHERE key = ?1", [STATE], |row| {
            row.get(0)
        })
        .optional()
        .map_err(failed)?;
    Ok(match state.as_deref() {
        Some("restored") => LibraryState::Restored,
        Some(_) => LibraryState::Ready,
        None if has_damaged(path) => LibraryState::Lost,
        None => LibraryState::Fresh,
    })
}

fn has_damaged(path: &Path) -> bool {
    let prefix = damaged_prefix(path);
    let folder = path.parent().and_then(|folder| fs::read_dir(folder).ok());
    folder.is_some_and(|entries| {
        entries
            .flatten()
            .any(|entry| entry.file_name().to_string_lossy().starts_with(&prefix))
    })
}

fn open_or_restore(path: &Path) -> Result<Connection, DocError> {
    let backup = backup_path(path);
    if path.exists() || !backup.exists() {
        match connect(path) {
            Ok(connection) => return Ok(connection),
            Err(error) if !is_damage(&error) => return Err(failed(error)),
            Err(_) => set_aside(path)?,
        }
    }
    if backup.exists() {
        // A crash halfway leaves only the copy with the other name.
        let copy = beside(path, ".tmp");
        fs::copy(&backup, &copy).map_err(failed)?;
        match connect(&copy).and_then(|connection| {
            set_state(&connection, "restored")?;
            // Back into one file, which can be renamed.
            connection.pragma_update(None, "journal_mode", "DELETE")
        }) {
            Ok(()) => {
                fs::File::open(&copy)
                    .and_then(|file| file.sync_all())
                    .map_err(failed)?;
                fs::rename(&copy, path).map_err(failed)?;
            }
            Err(error) if is_damage(&error) => {
                remove_files(&copy)?;
                set_aside(&backup)?;
            }
            Err(error) => return Err(failed(error)),
        }
    }
    connect(path).map_err(failed)
}

/// Opens and checks a library. Damage is reported as an error for which `is_damage` holds.
fn connect(path: &Path) -> rusqlite::Result<Connection> {
    connect_with(path, false).or_else(|error| {
        let is_full = matches!(
            error.sqlite_error_code(),
            Some(ErrorCode::DiskFull | ErrorCode::SystemIoFailure | ErrorCode::CannotOpen)
        );
        if is_full && path.exists() {
            connect_with(path, true)
        } else {
            Err(error)
        }
    })
}

/// `alone` works without the file that connections share, for which a full phone has no space. So
/// the library can still be read there.
fn connect_with(path: &Path, alone: bool) -> rusqlite::Result<Connection> {
    let connection = Connection::open(path)?;
    if alone {
        connection.pragma_update(None, "locking_mode", "EXCLUSIVE")?;
    }
    connection.busy_timeout(Duration::from_secs(10))?;
    let _: String = connection.query_row("PRAGMA journal_mode = WAL", [], |row| row.get(0))?;
    // A finished save survives an empty battery.
    connection.pragma_update(None, "synchronous", "FULL")?;
    let health: String = connection.query_row("PRAGMA quick_check(1)", [], |row| row.get(0))?;
    if health != "ok" {
        return Err(rusqlite::Error::SqliteFailure(
            rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_CORRUPT),
            Some(health),
        ));
    }
    connection.execute_batch(SCHEMA)?;
    connection.set_prepared_statement_cache_capacity(32);
    Ok(connection)
}

fn set_state(connection: &Connection, state: &str) -> rusqlite::Result<()> {
    connection.execute(
        "INSERT OR REPLACE INTO meta (key, value) VALUES (?1, ?2)",
        [STATE, state],
    )?;
    Ok(())
}

/// Keeps a damaged file, so that nothing in it is lost for good.
fn set_aside(path: &Path) -> Result<(), DocError> {
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |time| time.as_millis());
    // Both the library and its backup may be damaged in the same millisecond.
    let kept = (stamp..)
        .map(|n| path.with_file_name(format!("{}{n}.db", damaged_prefix(path))))
        .find(|kept| !kept.exists())
        .unwrap_or_else(|| beside(path, ".damaged"));
    fs::rename(path, &kept).map_err(failed)?;
    for ending in ["-wal", "-shm"] {
        let _ = fs::rename(beside(path, ending), beside(&kept, ending));
    }
    Ok(())
}

fn remove_files(path: &Path) -> Result<(), DocError> {
    for ending in ["", "-wal", "-shm"] {
        match fs::remove_file(beside(path, ending)) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                return Err(failed(error));
            }
            _ => {}
        }
    }
    Ok(())
}

/// Runs `action` on the library, which it opens first when needed. After damage it is closed, so
/// that the next `open` checks and restores it.
fn with<T>(
    path: &str,
    action: impl FnOnce(&mut Connection) -> rusqlite::Result<T>,
) -> Result<T, DocError> {
    let key = Path::new(path);
    let known = lock(&OPEN).get(key).cloned();
    let shared = match known {
        Some(shared) => shared,
        None => {
            open(path)?;
            lock(&OPEN)
                .get(key)
                .cloned()
                .ok_or_else(|| failed("sudah ditutup"))?
        }
    };
    let result = action(&mut lock(&shared));
    result.map_err(|error| {
        if is_damage(&error) {
            close(path);
        }
        failed(error)
    })
}

pub fn finish(path: &str) -> Result<(), DocError> {
    with(path, |connection| set_state(connection, "ready"))
}

pub fn close(path: &str) {
    lock(&OPEN).remove(Path::new(path));
}

pub fn discard(path: &str) -> Result<(), DocError> {
    close(path);
    remove_files(Path::new(path))
}

pub fn back_up(path: &str, max_age_hours: u32) -> Result<bool, DocError> {
    let path = Path::new(path);
    let backup = backup_path(path);
    let age = fs::metadata(&backup)
        .and_then(|file| file.modified())
        .ok()
        .map(|time| time.elapsed().unwrap_or_default());
    if age.is_some_and(|age| age < Duration::from_secs(u64::from(max_age_hours) * 3600)) {
        return Ok(false);
    }
    // A connection of its own, so that nobody has to wait for the copy.
    let connection =
        Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_WRITE).map_err(failed)?;
    connection
        .busy_timeout(Duration::from_secs(10))
        .map_err(failed)?;
    if state_of(path, &connection)? != LibraryState::Ready {
        return Ok(false);
    }
    let copy = beside(&backup, ".tmp");
    remove_files(&copy)?;
    connection
        .execute("VACUUM INTO ?1", [copy.to_string_lossy()])
        .map_err(failed)?;
    fs::File::open(&copy)
        .and_then(|file| file.sync_all())
        .and_then(|()| fs::rename(&copy, &backup))
        .map_err(failed)?;
    Ok(true)
}

const PLACE: &str = "id, name, group_id, number, created_at, updated_at";

fn place_from(row: &Row) -> rusqlite::Result<LibraryPlace> {
    Ok(LibraryPlace {
        id: row.get(0)?,
        name: row.get(1)?,
        group_id: row.get(2)?,
        number: row.get(3)?,
        created_at: row.get(4)?,
        updated_at: row.get(5)?,
    })
}

fn document_from(row: &Row) -> rusqlite::Result<LibraryDocument> {
    Ok(LibraryDocument {
        place: place_from(row)?,
        json: row.get(6)?,
        texts: Vec::new(),
    })
}

pub fn documents(path: &str) -> Result<Vec<LibraryDocument>, DocError> {
    with(path, |connection| {
        // Both reads see the library as it is at one moment.
        let connection = connection.transaction()?;
        let mut documents: Vec<_> = connection
            .prepare_cached(&format!(
                "SELECT {PLACE}, json FROM documents ORDER BY position"
            ))?
            .query_map([], document_from)?
            .collect::<Result<_, _>>()?;
        let mut texts: HashMap<String, Vec<LibraryText>> = HashMap::new();
        let mut statement =
            connection.prepare_cached("SELECT page_id, full_text, json, document_id FROM texts")?;
        let mut rows = statement.query([])?;
        while let Some(row) = rows.next()? {
            texts.entry(row.get(3)?).or_default().push(text_from(row)?);
        }
        for document in &mut documents {
            document.texts = texts.remove(&document.place.id).unwrap_or_default();
        }
        Ok(documents)
    })
}

fn text_from(row: &Row) -> rusqlite::Result<LibraryText> {
    Ok(LibraryText {
        page_id: row.get(0)?,
        full_text: row.get(1)?,
        json: row.get(2)?,
    })
}

pub fn document(path: &str, id: &str) -> Result<Option<LibraryDocument>, DocError> {
    with(path, |connection| {
        let connection = connection.transaction()?;
        let found = connection
            .prepare_cached(&format!(
                "SELECT {PLACE}, json FROM documents WHERE id = ?1"
            ))?
            .query_row([id], document_from)
            .optional()?;
        let Some(mut document) = found else {
            return Ok(None);
        };
        document.texts = connection
            .prepare_cached("SELECT page_id, full_text, json FROM texts WHERE document_id = ?1")?
            .query_map([id], text_from)?
            .collect::<Result<_, _>>()?;
        Ok(Some(document))
    })
}

pub fn places(path: &str) -> Result<Vec<LibraryPlace>, DocError> {
    with(path, |connection| {
        connection
            .prepare_cached(&format!("SELECT {PLACE} FROM documents ORDER BY position"))?
            .query_map([], place_from)?
            .collect()
    })
}

pub fn groups(path: &str) -> Result<Vec<LibraryGroup>, DocError> {
    with(path, |connection| {
        connection
            .prepare_cached("SELECT id, json FROM groups ORDER BY position")?
            .query_map([], |row| {
                Ok(LibraryGroup {
                    id: row.get(0)?,
                    json: row.get(1)?,
                })
            })?
            .collect()
    })
}

pub fn write(path: &str, change: &LibraryChange) -> Result<(), DocError> {
    with(path, |connection| {
        // Dropping it without `commit` undoes everything.
        let transaction = connection.transaction()?;
        for id in &change.removed {
            transaction
                .prepare_cached("DELETE FROM documents WHERE id = ?1")?
                .execute([id])?;
            transaction
                .prepare_cached("DELETE FROM texts WHERE document_id = ?1")?
                .execute([id])?;
        }
        // The first of several new documents ends up on top.
        for document in change.documents.iter().rev() {
            let known = position(&transaction, &document.place.id)?;
            let position = match known {
                Some(position) => position,
                None => top(&transaction)?,
            };
            put(&transaction, document, position)?;
        }
        for id in change.on_top.iter().rev() {
            let top = top(&transaction)?;
            transaction
                .prepare_cached("UPDATE documents SET position = ?2 WHERE id = ?1")?
                .execute(params![id, top])?;
        }
        for place in &change.places {
            transaction
                .prepare_cached(
                    "UPDATE documents SET name = ?2, group_id = ?3, number = ?4, updated_at = ?5
                     WHERE id = ?1",
                )?
                .execute(params![
                    place.id,
                    place.name,
                    place.group_id,
                    place.number,
                    place.updated_at
                ])?;
        }
        if let Some(groups) = &change.groups {
            put_groups(&transaction, groups)?;
        }
        transaction.commit()
    })
}

pub fn replace(
    path: &str,
    documents: Option<&[LibraryDocument]>,
    groups: Option<&[LibraryGroup]>,
) -> Result<(), DocError> {
    with(path, |connection| {
        let transaction = connection.transaction()?;
        if let Some(documents) = documents {
            transaction.execute_batch("DELETE FROM documents; DELETE FROM texts;")?;
            for (position, document) in (0i64..).zip(documents) {
                put(&transaction, document, position)?;
            }
        }
        if let Some(groups) = groups {
            put_groups(&transaction, groups)?;
        }
        transaction.commit()
    })
}

fn position(transaction: &Transaction, id: &str) -> rusqlite::Result<Option<i64>> {
    transaction
        .prepare_cached("SELECT position FROM documents WHERE id = ?1")?
        .query_row([id], |row| row.get(0))
        .optional()
}

/// The position above all others.
fn top(transaction: &Transaction) -> rusqlite::Result<i64> {
    transaction
        .prepare_cached("SELECT COALESCE(MIN(position), 0) - 1 FROM documents")?
        .query_row([], |row| row.get(0))
}

fn put(
    transaction: &Transaction,
    document: &LibraryDocument,
    position: i64,
) -> rusqlite::Result<()> {
    let place = &document.place;
    transaction
        .prepare_cached(
            "INSERT OR REPLACE INTO documents
             (id, position, group_id, number, name, created_at, updated_at, json)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
        )?
        .execute(params![
            place.id,
            position,
            place.group_id,
            place.number,
            place.name,
            place.created_at,
            place.updated_at,
            document.json
        ])?;
    transaction
        .prepare_cached("DELETE FROM texts WHERE document_id = ?1")?
        .execute([&place.id])?;
    for text in &document.texts {
        transaction
            .prepare_cached(
                "INSERT OR REPLACE INTO texts (document_id, page_id, full_text, json)
                 VALUES (?1, ?2, ?3, ?4)",
            )?
            .execute(params![place.id, text.page_id, text.full_text, text.json])?;
    }
    Ok(())
}

fn put_groups(transaction: &Transaction, groups: &[LibraryGroup]) -> rusqlite::Result<()> {
    transaction.execute("DELETE FROM groups", [])?;
    for (position, group) in (0i64..).zip(groups) {
        transaction
            .prepare_cached(
                "INSERT OR REPLACE INTO groups (id, position, json) VALUES (?1, ?2, ?3)",
            )?
            .execute(params![group.id, position, group.json])?;
    }
    Ok(())
}
