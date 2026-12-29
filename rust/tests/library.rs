//! The library of documents: what is saved stays, also after a crash or damage.
use docscanner_core::api::library_api::*;
use std::fs;
use std::path::Path;

struct Library {
    folder: tempfile::TempDir,
}

impl Library {
    fn new() -> Self {
        let library = Self {
            folder: tempfile::tempdir().unwrap(),
        };
        assert_eq!(library.open(), LibraryState::Fresh);
        library_finish(library.path()).unwrap();
        library
    }

    fn file(&self, name: &str) -> std::path::PathBuf {
        self.folder.path().join(name)
    }

    fn path(&self) -> String {
        self.file("library.db").to_string_lossy().into_owned()
    }

    fn open(&self) -> LibraryState {
        library_open(self.path()).unwrap()
    }

    fn save(&self, document: LibraryDocument) {
        let change = LibraryChange {
            documents: vec![document],
            ..Default::default()
        };
        library_write(self.path(), change).unwrap();
    }

    fn ids(&self) -> Vec<String> {
        let documents = library_documents(self.path()).unwrap();
        documents.into_iter().map(|d| d.place.id).collect()
    }

    fn damaged_files(&self) -> usize {
        fs::read_dir(self.folder.path())
            .unwrap()
            .flatten()
            .filter(|entry| {
                let name = entry.file_name().to_string_lossy().into_owned();
                name.starts_with("library.") && name.contains("damaged-") && name.ends_with(".db")
            })
            .count()
    }
}

fn document(id: &str, name: &str) -> LibraryDocument {
    LibraryDocument {
        place: LibraryPlace {
            id: id.into(),
            name: name.into(),
            group_id: Some("g".into()),
            number: Some(3),
            created_at: "2026-01-01T08:00:00".into(),
            updated_at: "2026-01-01T08:00:00".into(),
        },
        json: format!("{{\"id\":\"{id}\"}}"),
        texts: vec![LibraryText {
            page_id: "p1".into(),
            full_text: "Nilai é 😀".into(),
            json: "{}".into(),
        }],
    }
}

/// Overwrites the middle of a file, like a failing memory card does.
fn damage(path: &Path) {
    let mut bytes = fs::read(path).unwrap();
    let from = bytes.len() / 8;
    bytes[from..].fill(0x5a);
    fs::write(path, bytes).unwrap();
}

#[test]
fn documents_and_groups_come_back_as_saved() {
    let library = Library::new();
    let (a, b) = (document("a", "Aditya"), document("b", "Bella"));
    library.save(a.clone());
    library.save(b.clone());
    let groups = vec![LibraryGroup {
        id: "g".into(),
        json: "{}".into(),
    }];
    library_replace(library.path(), None, Some(groups.clone())).unwrap();
    library_close(library.path());

    assert_eq!(library.open(), LibraryState::Ready);
    let saved = library_documents(library.path()).unwrap();
    assert_eq!(saved, vec![b, a.clone()], "the newest is first");
    assert_eq!(library_groups(library.path()).unwrap(), groups);
    let one = library_document(library.path(), "a".into()).unwrap();
    assert_eq!(one, Some(a));
    assert_eq!(library_document(library.path(), "x".into()).unwrap(), None);
}

#[test]
fn a_known_document_keeps_its_position_unless_it_goes_on_top() {
    let library = Library::new();
    for id in ["a", "b", "c"] {
        library.save(document(id, id));
    }
    let mut changed = document("a", "Aditya");
    changed.texts.clear();
    library.save(changed.clone());
    assert_eq!(library.ids(), ["c", "b", "a"]);
    let one = library_document(library.path(), "a".into()).unwrap();
    assert_eq!(one, Some(changed), "texts that are gone do not stay behind");
    let change = LibraryChange {
        on_top: vec!["a".into()],
        removed: vec!["b".into()],
        ..Default::default()
    };
    library_write(library.path(), change).unwrap();
    assert_eq!(library.ids(), ["a", "c"]);
}

#[test]
fn a_change_of_place_leaves_the_pages_and_texts_alone() {
    let library = Library::new();
    let before = document("a", "Aditya");
    library.save(before.clone());
    let mut place = before.place.clone();
    place.name = "Aditya N".into();
    place.number = None;
    let change = LibraryChange {
        places: vec![place.clone()],
        ..Default::default()
    };
    library_write(library.path(), change).unwrap();
    assert_eq!(library_places(library.path()).unwrap(), [place.clone()]);
    let saved = library_documents(library.path()).unwrap().remove(0);
    assert_eq!((saved.json, saved.texts), (before.json, before.texts));
    assert_eq!(saved.place, place);
}

#[test]
fn changes_from_many_threads_are_all_kept() {
    let library = Library::new();
    std::thread::scope(|scope| {
        for thread in 0..8 {
            let library = &library;
            scope.spawn(move || {
                for i in 0..10 {
                    library.save(document(&format!("{thread}_{i}"), "x"));
                    library_documents(library.path()).unwrap();
                }
            });
        }
    });
    assert_eq!(library.ids().len(), 80);
}

#[test]
fn a_change_that_fails_halfway_changes_nothing() {
    let library = Library::new();
    library.save(document("a", "Aditya"));
    let sql = rusqlite::Connection::open(library.path()).unwrap();
    sql.execute_batch(
        "CREATE TRIGGER full BEFORE INSERT ON groups
         BEGIN SELECT RAISE(ABORT, 'full'); END;",
    )
    .unwrap();
    let change = LibraryChange {
        documents: vec![document("b", "Bella")],
        removed: vec!["a".into()],
        groups: Some(vec![LibraryGroup {
            id: "g".into(),
            json: "{}".into(),
        }]),
        ..Default::default()
    };
    assert!(library_write(library.path(), change).is_err());
    assert_eq!(library.ids(), ["a"]);
}

#[test]
fn a_save_that_the_phone_did_not_finish_is_undone() {
    let library = Library::new();
    library.save(document("a", "Aditya"));
    library.save(document("b", "Bella"));
    // As they are on disk at the moment the phone switches off, with the last save cut short.
    let other = tempfile::tempdir().unwrap();
    let copy = other.path().join("library.db");
    fs::copy(library.path(), &copy).unwrap();
    let wal = fs::read(library.file("library.db-wal")).unwrap();
    fs::write(
        other.path().join("library.db-wal"),
        &wal[..wal.len() - 2000],
    )
    .unwrap();
    let copy = copy.to_string_lossy().into_owned();
    assert_eq!(library_open(copy.clone()).unwrap(), LibraryState::Ready);
    let saved = library_documents(copy).unwrap();
    assert_eq!(saved, [document("a", "Aditya")]);
}

#[test]
fn a_damaged_library_is_kept_and_its_backup_takes_over() {
    let library = Library::new();
    library.save(document("a", "Aditya"));
    assert!(library_back_up(library.path(), 24).unwrap());
    assert!(!library_back_up(library.path(), 24).unwrap(), "once a day");
    library.save(document("b", "Bella"));
    library_close(library.path());
    damage(library.path().as_ref());

    assert_eq!(library.open(), LibraryState::Restored);
    assert_eq!(library.ids(), ["a"]);
    assert_eq!(library.damaged_files(), 1);
    // Until Dart has looked for what is missing, it is asked for again.
    library_close(library.path());
    assert_eq!(library.open(), LibraryState::Restored);
    assert!(!library_back_up(library.path(), 0).unwrap());
    library_finish(library.path()).unwrap();
    library_close(library.path());
    assert_eq!(library.open(), LibraryState::Ready);
}

#[test]
fn without_a_usable_backup_it_starts_empty_and_says_so() {
    let library = Library::new();
    library.save(document("a", "Aditya"));
    library_back_up(library.path(), 24).unwrap();
    library_close(library.path());
    fs::write(library.path(), "not a database, but long enough to look at").unwrap();
    fs::write(library.file("library.backup.db"), vec![7; 9000]).unwrap();

    assert_eq!(library.open(), LibraryState::Lost);
    assert!(library.ids().is_empty());
    assert_eq!(library.damaged_files(), 2, "both are kept");
    library_close(library.path());
    assert_eq!(library.open(), LibraryState::Lost);
    library_finish(library.path()).unwrap();
    assert_eq!(library.open(), LibraryState::Ready);
}

#[test]
fn a_discarded_library_is_fresh_again() {
    let library = Library::new();
    library.save(document("a", "Aditya"));
    library_discard(library.path()).unwrap();
    assert_eq!(library.open(), LibraryState::Fresh);
    assert!(library.ids().is_empty());
}
