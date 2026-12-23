#[derive(thiserror::Error, Debug, Clone)]
pub enum DocError {
    #[error("File tidak ditemukan: {0}")]
    FileNotFound(String),
    #[error("Gagal membaca gambar: {0}")]
    DecodeFailed(String),
    #[error("Koordinat potong tidak valid: {0}")]
    InvalidQuad(String),
    #[error("Gagal membuat PDF: {0}")]
    PdfBuildFailed(String),
    #[error("Kesalahan penyimpanan: {0}")]
    IoError(String),
    #[error("Kamera bermasalah: {0}")]
    CameraFailed(String),
}
