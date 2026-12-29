use crate::error::DocError;
use crate::imaging::codec::{decode_rgb_upright_uncached, load_view, load_view_once, VIEW_SIDE};
use crate::imaging::composite::composite_signatures;
use crate::imaging::filters::{apply_brightness_contrast, apply_document_filter};
use crate::imaging::geometry::{apply_rotations, downscale_to_max_dim, warp_perspective_quad};
use crate::pipeline::recipe::{DocumentFilter, PageEditRecipe};
use image::RgbImage;

/// A 12 MP photo takes about 37 MB in memory, so only a few are open at the same time. Phones
/// with little memory would otherwise close the app when a long document is saved.
pub const FULL_PHOTOS_AT_ONCE: usize = 3;

/// Whether this size needs every pixel of the photo. A crop enlarges part of the picture, so it
/// needs the full photo sooner.
pub fn needs_full_photo(recipe: &PageEditRecipe, max_dimension: Option<u32>) -> bool {
    let enough = if recipe.crop_quad.is_some() {
        1600
    } else {
        VIEW_SIDE
    };
    max_dimension.is_none_or(|max_dim| max_dim > enough)
}

/// Stage 1-3: Decode -> 4-point Perspective Warp (or parallel downscale) -> Quarter & Fine Rotations.
pub fn execute_geometry_stage(
    recipe: &PageEditRecipe,
    max_dimension: Option<u32>,
) -> Result<RgbImage, DocError> {
    let source = &recipe.source_path;
    if needs_full_photo(recipe, max_dimension) {
        full_photo_geometry(recipe, max_dimension)
    } else {
        view_geometry(recipe, &*load_view(source)?, max_dimension)
    }
}

fn full_photo_geometry(
    recipe: &PageEditRecipe,
    max_dimension: Option<u32>,
) -> Result<RgbImage, DocError> {
    let cropped = {
        let full = decode_rgb_upright_uncached(&recipe.source_path)?;
        match (&recipe.crop_quad, max_dimension) {
            (Some(quad), _) => warp_perspective_quad(&full, quad, max_dimension)?,
            (None, Some(max_dim)) if full.width().max(full.height()) > max_dim => {
                downscale_to_max_dim(&full, max_dim)
            }
            (None, _) => full,
        }
    };
    Ok(rotate(recipe, cropped))
}

fn view_geometry(
    recipe: &PageEditRecipe,
    view: &RgbImage,
    max_dimension: Option<u32>,
) -> Result<RgbImage, DocError> {
    let cropped = match &recipe.crop_quad {
        Some(quad) => warp_perspective_quad(view, quad, max_dimension)?,
        None => downscale_to_max_dim(view, max_dimension.unwrap_or(VIEW_SIDE)),
    };
    Ok(rotate(recipe, cropped))
}

fn rotate(recipe: &PageEditRecipe, cropped: RgbImage) -> RgbImage {
    apply_rotations(cropped, recipe.rotation_quarters, recipe.fine_angle_deg)
}

/// Runs the whole recipe for one of many pages. The caller says whether to open the full photo or
/// its working copy, and pictures are not kept in memory afterwards.
pub fn execute_recipe_once(
    recipe: &PageEditRecipe,
    max_dimension: u32,
    full_photo: bool,
) -> Result<RgbImage, DocError> {
    let geo = if full_photo {
        full_photo_geometry(recipe, Some(max_dimension))?
    } else {
        let view = load_view_once(&recipe.source_path)?;
        view_geometry(recipe, &view, Some(max_dimension))?
    };
    execute_enhancement_stage(geo, recipe.filter, recipe)
}

/// Stage 4-6: DocumentFilter -> Brightness/Contrast LUT -> Signature Alpha Composite.
pub fn execute_enhancement_stage(
    geo_img: RgbImage,
    filter: DocumentFilter,
    recipe: &PageEditRecipe,
) -> Result<RgbImage, DocError> {
    let mut enhanced = apply_document_filter(geo_img, filter);
    apply_brightness_contrast(&mut enhanced, recipe.brightness, recipe.contrast);
    composite_signatures(&mut enhanced, &recipe.signatures)?;
    Ok(enhanced)
}

/// Runs the complete deterministic 6-stage non-destructive PageEditRecipe pipeline.
pub fn execute_recipe(
    recipe: &PageEditRecipe,
    max_dimension: Option<u32>,
) -> Result<RgbImage, DocError> {
    let geo = execute_geometry_stage(recipe, max_dimension)?;
    execute_enhancement_stage(geo, recipe.filter, recipe)
}
