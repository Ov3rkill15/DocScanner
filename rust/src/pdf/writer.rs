use crate::api::pdf_api::{OcrPageInput, PdfBuildResult, PdfExportOptions};
use crate::error::DocError;
use crate::pdf::budget::prepare_pages_for_pdf;
use crate::pdf::ocr_layer::{append_invisible_ocr_stream, sanitize_and_escape_pdf_text};
use crate::pipeline::recipe::PageEditRecipe;
use lopdf::{dictionary, text_string, Dictionary, Document, Object, ObjectId, Stream};
use rayon::prelude::*;
use std::fmt::Write as _;
use std::fs;
use std::path::Path;
use std::time::Instant;

const A4_SHORT_PT: f32 = 595.28;
const A4_LONG_PT: f32 = 841.89;

/// The size of the page for a picture: as large as fits on A4, upright or on its side, and in the
/// shape of the picture. That leaves no white border around it.
fn page_size(img_w: u32, img_h: u32) -> (f32, f32) {
    let (w, h) = (img_w.max(1) as f32, img_h.max(1) as f32);
    let (sheet_w, sheet_h) = if w > h {
        (A4_LONG_PT, A4_SHORT_PT)
    } else {
        (A4_SHORT_PT, A4_LONG_PT)
    };
    let scale = (sheet_w / w).min(sheet_h / h);
    (w * scale, h * scale)
}

fn save_lopdf_atomic(doc: &mut Document, output_path: &str) -> Result<u64, DocError> {
    let out_path = Path::new(output_path);
    if let Some(parent) = out_path.parent() {
        if !parent.as_os_str().is_empty() && !parent.exists() {
            fs::create_dir_all(parent)
                .map_err(|e| DocError::IoError(format!("{}: {}", parent.display(), e)))?;
        }
    }

    let tmp_path = format!("{}.tmp", output_path);
    doc.save(&tmp_path)
        .map_err(|e| DocError::PdfBuildFailed(format!("Gagal menulis PDF {}: {}", tmp_path, e)))?;

    fs::rename(&tmp_path, out_path).or_else(|_| {
        let res = fs::copy(&tmp_path, out_path).map(|_| ());
        let _ = fs::remove_file(&tmp_path);
        res.map_err(|e| DocError::IoError(format!("{}: {}", output_path, e)))
    })?;

    let final_bytes = fs::metadata(out_path)
        .map(|m| m.len())
        .map_err(|e| DocError::IoError(format!("{}: {}", output_path, e)))?;
    Ok(final_bytes)
}

/// Draws a page: its picture, the invisible recognized text, the watermark, and the page number.
fn page_content(
    (img_w, img_h): (u32, u32),
    ocr: Option<&OcrPageInput>,
    watermark: Option<&(String, usize)>,
    page_number: Option<(usize, usize)>,
) -> Stream {
    let (page_w, page_h) = page_size(img_w, img_h);

    let mut ops = String::with_capacity(1024);
    let _ = writeln!(ops, "q\n{page_w:.2} 0 0 {page_h:.2} 0 0 cm\n/Im0 Do\nQ");

    // Invisible searchable OCR layer (3 Tr)
    if let Some(ocr) = ocr {
        append_invisible_ocr_stream(&mut ops, ocr, 0.0, 0.0, page_w, page_h);
    }

    // Translucent diagonal watermark
    if let Some(&(ref wm, letters)) = watermark {
        let cos_a = 0.81915f32;
        let sin_a = 0.57358f32;
        // Smaller where a long text or a narrow page, such as a receipt, leaves less room. Capitals
        // are up to 0.72 wide.
        let per_letter = 0.72 * letters as f32;
        let font_sz = 42.0f32
            .min(page_w / (per_letter * cos_a + sin_a))
            .min(page_h / (per_letter * sin_a + cos_a));
        let approx_w = (letters as f32) * font_sz * 0.6;
        let cx = page_w * 0.5 - (approx_w * 0.5 * cos_a);
        let cy = page_h * 0.5 - (approx_w * 0.5 * sin_a);
        let _ = writeln!(
            ops,
            "q\n/GS1 gs\n0.22 0.20 0.18 rg\nBT\n/F1 {:.1} Tf\n0 Tr\n100 Tz\n{:.4} {:.4} -{:.4} {:.4} {:.2} {:.2} Tm\n({}) Tj\nET\nQ",
            font_sz, cos_a, sin_a, sin_a, cos_a, cx, cy, wm
        );
    }

    // Bottom-center page number pill "{i+1} / {N}"
    if let Some((number, count)) = page_number {
        let label = format!("{} / {}", number, count);
        // Close to the edge and small on a short page, because it covers a part of the photo.
        let scale = (page_w.min(page_h) / A4_SHORT_PT).clamp(0.4, 1.0);
        let font_sz = 9.5 * scale;
        let text_w = (label.len() as f32) * font_sz * 0.52;
        let pill_w = text_w + 14.0 * scale;
        let pill_x = (page_w - pill_w) * 0.5;
        let txt_x = (page_w - text_w) * 0.5;
        let _ = writeln!(
            ops,
            "q\n1 1 1 rg\n{:.2} {:.2} {:.2} {:.2} re f\n0.15 0.13 0.12 rg\nBT\n/F1 {:.1} Tf\n0 Tr\n100 Tz\n1 0 0 1 {:.2} {:.2} Tm\n({}) Tj\nET\nQ",
            pill_x,
            6.0 * scale,
            pill_w,
            14.0 * scale,
            font_sz,
            txt_x,
            9.8 * scale,
            label
        );
    }

    let mut stream = Stream::new(dictionary! {}, ops.into_bytes());
    // Recognized text gets several times smaller, which leaves more room for the pictures.
    if stream.content.len() > 1024 {
        let _ = stream.compress();
    }
    stream
}

/// Makes the pages within the size limit (see `prepare_pages_for_pdf`) and writes the PDF.
pub fn build_pdf_impl(
    recipes: &[PageEditRecipe],
    ocr_pages: Option<&[OcrPageInput]>,
    options: &PdfExportOptions,
    output_path: &str,
) -> Result<PdfBuildResult, DocError> {
    if recipes.is_empty() {
        return Err(DocError::PdfBuildFailed(
            "Tidak ada halaman untuk diekspor ke PDF".to_string(),
        ));
    }

    let started = Instant::now();
    let total_pages = recipes.len();
    // The escaped text, and how many letters it shows.
    let watermark = options
        .watermark_text
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|s| (sanitize_and_escape_pdf_text(s), s.chars().count()));
    let content = |idx: usize, width: u32, height: u32| -> Stream {
        let ocr = ocr_pages.filter(|_| options.make_searchable);
        let page_number = options.show_page_numbers.then_some((idx + 1, total_pages));
        page_content(
            (width, height),
            ocr.and_then(|pages| pages.get(idx)),
            watermark.as_ref(),
            page_number,
        )
    };
    // The text of a page takes about the same number of bytes whatever the size of its picture.
    let text_bytes: usize = (0..total_pages)
        .into_par_iter()
        .map(|idx| content(idx, 1240, 1754).content.len())
        .sum();
    let overhead = 2048 + options.title.len() * 4 + total_pages * 700 + text_bytes * 21 / 20;
    let prepared_pages = prepare_pages_for_pdf(recipes, options.target_size_mb, overhead)?;

    let mut doc = Document::with_version("1.5");
    let pages_id = doc.new_object_id();

    let font_id = doc.add_object(dictionary! {
        "Type" => "Font",
        "Subtype" => "Type1",
        "BaseFont" => "Helvetica",
        "Encoding" => "WinAnsiEncoding",
    });

    let gs_wm_id = watermark.as_ref().map(|_| {
        doc.add_object(dictionary! {
            "Type" => "ExtGState",
            "ca" => 0.22_f32,
            "CA" => 0.22_f32,
        })
    });

    let mut page_ids = Vec::with_capacity(total_pages);

    for (idx, page) in prepared_pages.into_iter().enumerate() {
        let img_w = page.width.max(1);
        let img_h = page.height.max(1);

        let img_stream = Stream::new(
            dictionary! {
                "Type" => "XObject",
                "Subtype" => "Image",
                "Width" => img_w as i64,
                "Height" => img_h as i64,
                "ColorSpace" => if page.gray { "DeviceGray" } else { "DeviceRGB" },
                "BitsPerComponent" => 8_i64,
                "Filter" => "DCTDecode",
            },
            page.jpeg_bytes,
        );
        let img_id = doc.add_object(img_stream);

        let content_id = doc.add_object(content(idx, img_w, img_h));
        let (page_w, page_h) = page_size(img_w, img_h);

        let mut resources = dictionary! {
            "XObject" => dictionary! { "Im0" => img_id },
            "Font" => dictionary! { "F1" => font_id },
        };
        if let Some(gs_id) = gs_wm_id {
            resources.set("ExtGState", dictionary! { "GS1" => gs_id });
        }

        let page_id = doc.add_object(dictionary! {
            "Type" => "Page",
            "Parent" => pages_id,
            "MediaBox" => vec![0.into(), 0.into(), page_w.into(), page_h.into()],
            "Resources" => resources,
            "Contents" => content_id,
        });
        page_ids.push(Object::Reference(page_id));
    }

    doc.objects.insert(
        pages_id,
        Object::Dictionary(dictionary! {
            "Type" => "Pages",
            "Kids" => page_ids,
            "Count" => total_pages as i64,
        }),
    );

    let info_id = doc.add_object(dictionary! {
        // lopdf escapes the text itself, and stores a title that is not ASCII as UTF-16.
        "Title" => text_string(options.title.trim()),
        "Producer" => Object::string_literal("DocScanner v2 Rust Engine"),
    });

    let catalog_id = doc.add_object(dictionary! {
        "Type" => "Catalog",
        "Pages" => pages_id,
    });

    doc.trailer.set("Root", catalog_id);
    doc.trailer.set("Info", info_id);

    let final_bytes = save_lopdf_atomic(&mut doc, output_path)?;
    let elapsed_ms = started.elapsed().as_millis() as u64;

    Ok(PdfBuildResult {
        output_path: output_path.to_string(),
        final_bytes,
        page_count: total_pages as u32,
        elapsed_ms,
    })
}

/// Copies down inherited MediaBox, CropBox, Rotate, and Resources from parent /Pages nodes onto a /Page dict
/// before reparenting so lossless merge/reorder never drops inherited page attributes.
fn materialize_inherited_page_attrs(doc: &mut Document, page_id: ObjectId) {
    const INHERITABLE: [&[u8]; 4] = [b"Resources", b"MediaBox", b"CropBox", b"Rotate"];
    let mut missing: Vec<&[u8]> = Vec::new();
    let mut current_parent: Option<ObjectId> = None;

    if let Ok(page_dict) = doc.get_object(page_id).and_then(Object::as_dict) {
        for &key in &INHERITABLE {
            if !page_dict.has(key) {
                missing.push(key);
            }
        }
        current_parent = page_dict
            .get(b"Parent")
            .ok()
            .and_then(|o| o.as_reference().ok());
    }

    if missing.is_empty() {
        return;
    }

    let mut found: Vec<(Vec<u8>, Object)> = Vec::new();
    let mut depth = 0usize;
    while let Some(pid) = current_parent {
        if missing.is_empty() || depth > 16 {
            break;
        }
        depth += 1;
        if let Ok(pdict) = doc.get_object(pid).and_then(Object::as_dict) {
            missing.retain(|&key| {
                if let Ok(val) = pdict.get(key) {
                    found.push((key.to_vec(), val.clone()));
                    false
                } else {
                    true
                }
            });
            current_parent = pdict
                .get(b"Parent")
                .ok()
                .and_then(|o| o.as_reference().ok());
        } else {
            break;
        }
    }

    if !found.is_empty() {
        if let Ok(page_dict) = doc.get_object_mut(page_id).and_then(Object::as_dict_mut) {
            for (k, v) in found {
                page_dict.set(k, v);
            }
        }
    }
}

/// A PDF with a password opens, but shows no pages. Leaving them out must not go unnoticed.
fn require_readable(doc: &Document, path: &Path) -> Result<(), DocError> {
    if !doc.get_pages().is_empty() {
        return Ok(());
    }
    let name = path.file_name().unwrap_or_default().to_string_lossy();
    let reason = if doc.is_encrypted() {
        "terkunci kata sandi"
    } else {
        "tidak punya halaman yang bisa dibaca"
    };
    Err(DocError::PdfBuildFailed(format!("{name} {reason}")))
}

/// Losslessly merges multiple PDF files into a single PDF document via lopdf object renumbering.
pub fn merge_pdfs_impl(
    input_pdf_paths: &[String],
    output_path: &str,
) -> Result<PdfBuildResult, DocError> {
    if input_pdf_paths.is_empty() {
        return Err(DocError::PdfBuildFailed(
            "Daftar PDF untuk digabung kosong".to_string(),
        ));
    }

    let started = Instant::now();
    let mut merged = Document::with_version("1.5");
    let mut next_max_id: u32 = 1;
    let mut all_page_ids: Vec<ObjectId> = Vec::new();

    for path_str in input_pdf_paths {
        let p = Path::new(path_str);
        if !p.exists() {
            return Err(DocError::FileNotFound(path_str.clone()));
        }
        let mut sub_doc = Document::load(p).map_err(|e| {
            DocError::PdfBuildFailed(format!("Gagal membaca PDF {}: {}", path_str, e))
        })?;

        require_readable(&sub_doc, p)?;
        sub_doc.renumber_objects_with(next_max_id);
        next_max_id = sub_doc.max_id + 1;

        let sub_pages: Vec<ObjectId> = sub_doc.get_pages().values().copied().collect();
        for &pid in &sub_pages {
            materialize_inherited_page_attrs(&mut sub_doc, pid);
        }

        all_page_ids.extend(sub_pages);
        for (oid, obj) in sub_doc.objects {
            merged.objects.insert(oid, obj);
        }
    }

    if all_page_ids.is_empty() {
        return Err(DocError::PdfBuildFailed(
            "Tidak ada halaman ditemukan pada PDF masukan".to_string(),
        ));
    }

    merged.max_id = next_max_id;
    let pages_root_id = merged.new_object_id();

    let mut kids = Vec::with_capacity(all_page_ids.len());
    for &pid in &all_page_ids {
        if let Ok(dict) = merged.get_object_mut(pid).and_then(Object::as_dict_mut) {
            dict.set("Parent", pages_root_id);
        }
        kids.push(Object::Reference(pid));
    }

    let page_count = kids.len() as u32;
    merged.objects.insert(
        pages_root_id,
        Object::Dictionary(dictionary! {
            "Type" => "Pages",
            "Kids" => kids,
            "Count" => page_count as i64,
        }),
    );

    let catalog_id = merged.add_object(dictionary! {
        "Type" => "Catalog",
        "Pages" => pages_root_id,
    });
    merged.trailer.set("Root", catalog_id);
    let _ = merged.prune_objects();

    let final_bytes = save_lopdf_atomic(&mut merged, output_path)?;
    let elapsed_ms = started.elapsed().as_millis() as u64;

    Ok(PdfBuildResult {
        output_path: output_path.to_string(),
        final_bytes,
        page_count,
        elapsed_ms,
    })
}

/// Losslessly reorders and/or deletes pages of an existing PDF (0-based page_indices) via lopdf.
pub fn reorder_pdf_pages_impl(
    input_pdf_path: &str,
    page_indices: &[u32],
    output_path: &str,
) -> Result<PdfBuildResult, DocError> {
    let in_path = Path::new(input_pdf_path);
    if !in_path.exists() {
        return Err(DocError::FileNotFound(input_pdf_path.to_string()));
    }
    if page_indices.is_empty() {
        return Err(DocError::PdfBuildFailed(
            "PDF harus memiliki minimal 1 halaman".to_string(),
        ));
    }

    let started = Instant::now();
    let mut doc = Document::load(in_path).map_err(|e| {
        DocError::PdfBuildFailed(format!("Gagal membaca PDF {}: {}", input_pdf_path, e))
    })?;

    require_readable(&doc, in_path)?;
    let orig_pages: Vec<ObjectId> = doc.get_pages().values().copied().collect();
    for &idx in page_indices {
        if (idx as usize) >= orig_pages.len() {
            return Err(DocError::PdfBuildFailed(format!(
                "Indeks halaman {} melebihi jumlah halaman ({})",
                idx,
                orig_pages.len()
            )));
        }
    }

    for &pid in &orig_pages {
        materialize_inherited_page_attrs(&mut doc, pid);
    }

    let new_pages_id = doc.new_object_id();
    let mut used_once = std::collections::HashSet::new();
    let mut new_kids = Vec::with_capacity(page_indices.len());

    for &idx in page_indices {
        let orig_pid = orig_pages[idx as usize];
        let target_pid = if used_once.insert(orig_pid) {
            orig_pid
        } else {
            let cloned_dict: Dictionary = doc
                .get_object(orig_pid)
                .and_then(Object::as_dict)
                .cloned()
                .map_err(|e| DocError::PdfBuildFailed(format!("Gagal menyalin halaman: {}", e)))?;
            doc.add_object(Object::Dictionary(cloned_dict))
        };

        if let Ok(pdict) = doc.get_object_mut(target_pid).and_then(Object::as_dict_mut) {
            pdict.set("Parent", new_pages_id);
        }
        new_kids.push(Object::Reference(target_pid));
    }

    let page_count = new_kids.len() as u32;
    doc.objects.insert(
        new_pages_id,
        Object::Dictionary(dictionary! {
            "Type" => "Pages",
            "Kids" => new_kids,
            "Count" => page_count as i64,
        }),
    );

    if let Ok(root_id) = doc.trailer.get(b"Root").and_then(Object::as_reference) {
        if let Ok(cat_dict) = doc.get_object_mut(root_id).and_then(Object::as_dict_mut) {
            cat_dict.set("Pages", new_pages_id);
        }
    } else {
        let catalog_id = doc.add_object(dictionary! {
            "Type" => "Catalog",
            "Pages" => new_pages_id,
        });
        doc.trailer.set("Root", catalog_id);
    }

    // Prune unreferenced deleted page dictionaries and image streams so file size drops cleanly
    let _ = doc.prune_objects();

    let final_bytes = save_lopdf_atomic(&mut doc, output_path)?;
    let elapsed_ms = started.elapsed().as_millis() as u64;

    Ok(PdfBuildResult {
        output_path: output_path.to_string(),
        final_bytes,
        page_count,
        elapsed_ms,
    })
}
