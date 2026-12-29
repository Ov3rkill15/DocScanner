use crate::error::DocError;
use std::fs::{self, File};
use std::io::{self, BufWriter};
use std::path::{Path, PathBuf};
use zip::write::SimpleFileOptions;
use zip::{CompressionMethod, ZipWriter};

/// Photos in a PDF are compressed already, so the files are only stored, which is much faster.
pub fn zip_folder_impl(source_dir: &Path, output_path: &Path) -> Result<u64, DocError> {
    let mut files = Vec::new();
    collect_files(source_dir, &mut files)
        .map_err(|e| DocError::IoError(format!("{}: {e}", source_dir.display())))?;
    files.sort();

    write_zip(source_dir, &files, output_path).map_err(|e| {
        let _ = fs::remove_file(output_path);
        DocError::IoError(format!("{}: {e}", output_path.display()))
    })
}

fn collect_files(dir: &Path, files: &mut Vec<PathBuf>) -> io::Result<()> {
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        if path.is_dir() {
            collect_files(&path, files)?;
        } else {
            files.push(path);
        }
    }
    Ok(())
}

fn write_zip(root: &Path, files: &[PathBuf], output_path: &Path) -> io::Result<u64> {
    let options = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
    let mut zip = ZipWriter::new(BufWriter::new(File::create(output_path)?));
    for file in files {
        let name = file.strip_prefix(root).unwrap_or(file);
        zip.start_file_from_path(name, options)?;
        io::copy(&mut File::open(file)?, &mut zip)?;
    }
    zip.finish()?
        .into_inner()
        .map_err(|e| e.into_error())?
        .sync_all()?;
    Ok(fs::metadata(output_path)?.len())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;

    #[test]
    fn folders_and_names_stay_the_same_in_the_zip() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("files");
        fs::create_dir_all(source.join("Dokumen 1")).unwrap();
        fs::write(source.join("Dokumen 1/01. Zoë.pdf"), b"one").unwrap();
        fs::write(source.join("02. Dodo.pdf"), b"two").unwrap();
        let out = dir.path().join("Kelas A.zip");

        let size = zip_folder_impl(&source, &out).unwrap();

        assert_eq!(size, fs::metadata(&out).unwrap().len());
        let mut zip = zip::ZipArchive::new(File::open(&out).unwrap()).unwrap();
        let names: Vec<_> = (0..zip.len())
            .map(|i| zip.by_index(i).unwrap().name().unwrap().into_owned())
            .collect();
        assert_eq!(names, ["02. Dodo.pdf", "Dokumen 1/01. Zoë.pdf"]);
        let mut text = String::new();
        zip.by_index(1).unwrap().read_to_string(&mut text).unwrap();
        assert_eq!(text, "one");
    }

    #[test]
    fn a_missing_folder_leaves_no_zip_behind() {
        let dir = tempfile::tempdir().unwrap();
        let out = dir.path().join("a.zip");
        assert!(zip_folder_impl(&dir.path().join("none"), &out).is_err());
        assert!(!out.exists());
    }
}
