use crate::error::DocError;
use crate::pipeline::recipe::PageEditRecipe;

#[derive(Clone, Debug)]
pub struct OcrLineInput {
    pub text: String,
    pub left: f32,
    pub top: f32,
    pub width: f32,
    pub height: f32,
}

#[derive(Clone, Debug)]
pub struct OcrPageInput {
    pub source_width: u32,
    pub source_height: u32,
    pub lines: Vec<OcrLineInput>,
}

#[derive(Clone, Debug)]
pub struct PdfExportOptions {
    pub title: String,
    pub target_size_mb: f32,
    pub show_page_numbers: bool,
    pub watermark_text: Option<String>,
    pub make_searchable: bool,
}

#[derive(Clone, Debug)]
pub struct PdfSizeEstimate {
    pub estimated_bytes: u64,
    pub effective_dpi: u32,
    pub page_count: u32,
}

#[derive(Clone, Debug)]
pub struct PdfBuildResult {
    pub output_path: String,
    pub final_bytes: u64,
    pub page_count: u32,
    pub elapsed_ms: u64,
}

/// Fast size & DPI estimator for ExportScreen slider (matches DPI curve 72..300 dpi).
pub fn estimate_pdf_size(
    recipes: Vec<PageEditRecipe>,
    target_size_mb: f32,
    make_searchable: bool,
) -> Result<PdfSizeEstimate, DocError> {
    crate::pdf::budget::estimate_pdf_size_impl(&recipes, target_size_mb, make_searchable)
}

/// Single-pass parallel PDF builder with per-page RAM binary search + optional Tr 3 OCR layer.
pub fn build_pdf(
    recipes: Vec<PageEditRecipe>,
    ocr_pages: Option<Vec<OcrPageInput>>,
    options: PdfExportOptions,
    output_path: String,
) -> Result<PdfBuildResult, DocError> {
    crate::pdf::writer::build_pdf_impl(&recipes, ocr_pages.as_deref(), &options, &output_path)
}

/// Lossless PDF merge via lopdf without re-rasterizing pages.
pub fn merge_pdfs(
    input_pdf_paths: Vec<String>,
    output_path: String,
) -> Result<PdfBuildResult, DocError> {
    crate::pdf::writer::merge_pdfs_impl(&input_pdf_paths, &output_path)
}

/// Lossless PDF page subset/reorder via lopdf (page_indices are 0-based).
pub fn reorder_pdf_pages(
    input_pdf_path: String,
    page_indices: Vec<u32>,
    output_path: String,
) -> Result<PdfBuildResult, DocError> {
    crate::pdf::writer::reorder_pdf_pages_impl(&input_pdf_path, &page_indices, &output_path)
}

/// Puts everything inside `source_dir`, folders included, in one ZIP. Returns its size in bytes.
pub fn zip_folder(source_dir: String, output_path: String) -> Result<u64, DocError> {
    crate::pdf::archive::zip_folder_impl(source_dir.as_ref(), output_path.as_ref())
}
