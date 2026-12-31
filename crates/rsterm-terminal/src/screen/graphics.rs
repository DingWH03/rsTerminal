//! Terminal graphics protocols (Sixel, Kitty graphics APC, iTerm2 OSC 1337).

use super::osc::decode_base64;
use super::*;

const MAX_IMAGE_BYTES: usize = 1_500_000;
const MAX_IMAGES: usize = 16;
const MAX_PIXELS: usize = 1024 * 1024;
const MAX_DIMENSION: u32 = 1024;

impl Screen {
    pub(super) fn handle_sixel(&mut self, payload: &str) {
        let Some((w, h, png)) = decode_sixel(payload) else {
            return;
        };
        self.place_image_png(png, w, h, None, None, None);
    }

    pub(super) fn handle_osc1337(&mut self, rest: &str) {
        let Some(rest) = rest.strip_prefix("File=") else {
            return;
        };
        // iTerm2 uses `File=key=value;...:base64`. Accept either ':' or ';'
        // between parameters in addition to the final ':' separator.
        let Some((params, payload)) = rest.rsplit_once(':') else {
            return;
        };
        let mut inline = true;
        let mut cols_hint = None;
        let mut rows_hint = None;
        for token in params.split([';', ':']) {
            let Some((key, value)) = token.split_once('=') else {
                continue;
            };
            match key {
                "inline" => inline = value != "0",
                "width" => cols_hint = parse_dimension_hint(value, self.cell_pixel_width),
                "height" => rows_hint = parse_dimension_hint(value, self.cell_pixel_height),
                _ => {}
            }
        }
        if !inline {
            return;
        }
        let Some(bytes) = decode_base64(payload) else {
            return;
        };
        let Some((w, h)) = png_dimensions(&bytes) else {
            return;
        };
        self.place_image_png(bytes, w, h, cols_hint, rows_hint, None);
    }

    pub(super) fn handle_apc(&mut self, data: &str) {
        let Some(payload) = data.strip_prefix('G') else {
            return;
        };
        self.handle_kitty_graphics(payload);
    }

    fn handle_kitty_graphics(&mut self, payload: &str) {
        let (control, encoded) = payload
            .split_once(';')
            .map(|(c, p)| (c, Some(p)))
            .unwrap_or((payload, None));
        let mut action = "t";
        let mut format = 100u32;
        let mut id = 1u32;
        let mut columns = None;
        let mut rows = None;
        let mut more = false;
        let mut quiet = 0u32;
        for pair in control.split(',') {
            let Some((key, value)) = pair.split_once('=') else {
                continue;
            };
            match key {
                "a" => action = value,
                "f" => format = value.parse().unwrap_or(0),
                "i" => id = value.parse().unwrap_or(1),
                "c" => columns = value.parse::<usize>().ok().filter(|v| *v > 0),
                "r" => rows = value.parse::<usize>().ok().filter(|v| *v > 0),
                "m" => more = value == "1",
                "q" => quiet = value.parse().unwrap_or(0),
                _ => {}
            }
        }
        let respond = |screen: &mut Screen, ok: bool| {
            if quiet >= 2 {
                return;
            }
            let msg = if ok { "OK" } else { "EINVAL" };
            let reply = format!("\x1b_Gi={id};{msg}\x1b\\");
            screen
                .outgoing
                .push(TermEvent::Response(reply.into_bytes()));
        };
        match action {
            "t" | "T" => {
                if format != 100 {
                    respond(self, false);
                    return;
                }
                let Some(encoded) = encoded else {
                    respond(self, false);
                    return;
                };
                if encoded.len() > MAX_IMAGE_BYTES * 2 {
                    respond(self, false);
                    return;
                }
                let entry = self.kitty_chunks.entry(id).or_default();
                if entry.len() + encoded.len() > MAX_IMAGE_BYTES * 2 {
                    self.kitty_chunks.remove(&id);
                    respond(self, false);
                    return;
                }
                entry.push_str(encoded);
                if more {
                    return;
                }
                let all = self.kitty_chunks.remove(&id).unwrap_or_default();
                let Some(bytes) = decode_base64(&all) else {
                    respond(self, false);
                    return;
                };
                let Some((w, h)) = png_dimensions(&bytes) else {
                    respond(self, false);
                    return;
                };
                if self.kitty_images.len() >= 8
                    && !self.kitty_images.contains_key(&id)
                    && let Some(first) = self.kitty_images.keys().next().copied()
                {
                    self.kitty_images.remove(&first);
                }
                self.kitty_images.insert(id, bytes.clone());
                if action == "T" {
                    self.place_image_png(bytes, w, h, columns, rows, Some(id));
                }
                respond(self, true);
            }
            "p" => {
                let Some(bytes) = self.kitty_images.get(&id).cloned() else {
                    respond(self, false);
                    return;
                };
                let Some((w, h)) = png_dimensions(&bytes) else {
                    respond(self, false);
                    return;
                };
                self.place_image_png(bytes, w, h, columns, rows, Some(id));
                respond(self, true);
            }
            "d" => {
                if id == 0 {
                    self.kitty_images.clear();
                    self.screen_images.clear();
                } else {
                    self.kitty_images.remove(&id);
                    self.screen_images
                        .retain(|image| image.kitty_id != Some(id));
                }
                respond(self, true);
            }
            _ => respond(self, false),
        }
    }

    fn place_image_png(
        &mut self,
        png: Vec<u8>,
        width_px: u32,
        height_px: u32,
        cols_hint: Option<usize>,
        rows_hint: Option<usize>,
        kitty_id: Option<u32>,
    ) {
        if png.is_empty()
            || png.len() > MAX_IMAGE_BYTES
            || width_px == 0
            || height_px == 0
            || width_px > 4096
            || height_px > 4096
            || self.cols == 0
            || self.rows == 0
        {
            return;
        }
        let cell_w = self.cell_pixel_width.max(1);
        let cell_h = self.cell_pixel_height.max(1);
        let mut cols = cols_hint.unwrap_or_else(|| width_px.div_ceil(cell_w).max(1) as usize);
        let mut rows = rows_hint.unwrap_or_else(|| height_px.div_ceil(cell_h).max(1) as usize);
        // Preserve the image aspect ratio when only one dimension was hinted.
        if let Some(c) = cols_hint
            && rows_hint.is_none()
        {
            let display_w = (c as f64) * f64::from(cell_w);
            let display_h = display_w * f64::from(height_px) / f64::from(width_px);
            rows = (display_h / f64::from(cell_h)).ceil().max(1.0) as usize;
        } else if let Some(r) = rows_hint
            && cols_hint.is_none()
        {
            let display_h = (r as f64) * f64::from(cell_h);
            let display_w = display_h * f64::from(width_px) / f64::from(height_px);
            cols = (display_w / f64::from(cell_w)).ceil().max(1.0) as usize;
        }
        cols = cols.clamp(1, 256);
        rows = rows.clamp(1, 256);
        let col = self.cursor_x.min(self.cols.saturating_sub(1));
        let row = self.cursor_y.min(self.rows.saturating_sub(1));
        let id = self.next_image_id;
        self.next_image_id = self.next_image_id.wrapping_add(1).max(1);
        if self.screen_images.len() >= MAX_IMAGES {
            self.screen_images.remove(0);
        }
        self.screen_images.push(ScreenImage {
            id,
            kitty_id,
            row,
            col,
            cols: cols.min(self.cols),
            rows: rows.min(self.rows),
            png,
        });
    }

    pub(super) fn clamp_images_to_screen(&mut self, rows: usize, cols: usize) {
        self.screen_images
            .retain(|image| image.row < rows && image.col < cols);
    }
}

fn parse_dimension_hint(value: &str, cell_px: u32) -> Option<usize> {
    let value = value.trim();
    if let Some(px) = value.strip_suffix("px") {
        let px = px.parse::<u32>().ok()?;
        if px == 0 {
            return None;
        }
        return Some(((px + cell_px.max(1) - 1) / cell_px.max(1)).max(1) as usize);
    }
    value.parse::<usize>().ok().filter(|v| *v > 0)
}

fn png_dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    if bytes.len() < 24 || !bytes.starts_with(b"\x89PNG\r\n\x1a\n") || &bytes[12..16] != b"IHDR" {
        return None;
    }
    let width = u32::from_be_bytes(bytes[16..20].try_into().ok()?);
    let height = u32::from_be_bytes(bytes[20..24].try_into().ok()?);
    if width == 0
        || height == 0
        || width > 4096
        || height > 4096
        || (width as usize).saturating_mul(height as usize) > MAX_PIXELS
    {
        return None;
    }
    Some((width, height))
}

fn decode_sixel(payload: &str) -> Option<(u32, u32, Vec<u8>)> {
    let max_dim = MAX_DIMENSION as usize;
    let mut pixels = vec![0u8; max_dim * max_dim * 4];
    let mut palette = vec![(0u8, 0u8, 0u8); 256];
    palette[0] = (0, 0, 0);
    let mut current_color = 0usize;
    let mut x = 0usize;
    let mut y = 0usize;
    let mut max_x = 0usize;
    let mut max_y = 0usize;
    let mut declared_w = 0usize;
    let mut declared_h = 0usize;
    let bytes = payload.as_bytes();
    let mut i = 0usize;
    let read_num = |bytes: &[u8], i: &mut usize| -> Option<i64> {
        let start = *i;
        while *i < bytes.len() && bytes[*i].is_ascii_digit() {
            *i += 1;
        }
        if *i == start {
            return None;
        }
        std::str::from_utf8(&bytes[start..*i]).ok()?.parse().ok()
    };
    while i < bytes.len() {
        match bytes[i] {
            b'"' => {
                i += 1;
                let _pan = read_num(bytes, &mut i);
                if i < bytes.len() && bytes[i] == b';' {
                    i += 1;
                }
                let _pad = read_num(bytes, &mut i);
                if i < bytes.len() && bytes[i] == b';' {
                    i += 1;
                }
                let w = read_num(bytes, &mut i).unwrap_or(0).max(0) as usize;
                if i < bytes.len() && bytes[i] == b';' {
                    i += 1;
                }
                let h = read_num(bytes, &mut i).unwrap_or(0).max(0) as usize;
                if w > 0 && h > 0 {
                    declared_w = w.min(max_dim);
                    declared_h = h.min(max_dim);
                }
            }
            b'#' => {
                i += 1;
                let Some(color) = read_num(bytes, &mut i) else {
                    continue;
                };
                current_color = color.clamp(0, 255) as usize;
                if i < bytes.len() && bytes[i] == b';' {
                    i += 1;
                    let Some(mode) = read_num(bytes, &mut i) else {
                        continue;
                    };
                    if mode == 2 {
                        let mut vals = [0i64; 3];
                        for val in &mut vals {
                            if i < bytes.len() && bytes[i] == b';' {
                                i += 1;
                            }
                            *val = read_num(bytes, &mut i).unwrap_or(0);
                        }
                        palette[current_color] = (
                            ((vals[0].clamp(0, 100) * 255) / 100) as u8,
                            ((vals[1].clamp(0, 100) * 255) / 100) as u8,
                            ((vals[2].clamp(0, 100) * 255) / 100) as u8,
                        );
                    }
                }
            }
            b'!' => {
                i += 1;
                let repeat = read_num(bytes, &mut i).unwrap_or(1).clamp(1, 64) as usize;
                if i >= bytes.len() {
                    break;
                }
                let ch = bytes[i];
                if (b'?'..=b'~').contains(&ch) {
                    paint_sixel(
                        &mut pixels,
                        max_dim,
                        &mut x,
                        &mut y,
                        &mut max_x,
                        &mut max_y,
                        ch,
                        repeat,
                        palette[current_color],
                    );
                    i += 1;
                }
            }
            b'$' => {
                x = 0;
                i += 1;
            }
            b'-' => {
                x = 0;
                y = y.saturating_add(6);
                if y >= max_dim {
                    y = max_dim.saturating_sub(6);
                }
                i += 1;
            }
            b'?'..=b'~' => {
                let ch = bytes[i];
                paint_sixel(
                    &mut pixels,
                    max_dim,
                    &mut x,
                    &mut y,
                    &mut max_x,
                    &mut max_y,
                    ch,
                    1,
                    palette[current_color],
                );
                i += 1;
            }
            _ => i += 1,
        }
    }
    let width = if declared_w > 0 {
        declared_w
    } else {
        max_x.min(max_dim)
    };
    let height = if declared_h > 0 {
        declared_h
    } else {
        max_y.min(max_dim)
    };
    if width == 0 || height == 0 || width.saturating_mul(height) > MAX_PIXELS {
        return None;
    }
    let mut rgba = vec![0u8; width * height * 4];
    for row in 0..height {
        let src = &pixels[row * max_dim * 4..(row * max_dim + width) * 4];
        rgba[row * width * 4..(row + 1) * width * 4].copy_from_slice(src);
    }
    let mut out = Vec::new();
    {
        let mut encoder = png::Encoder::new(&mut out, width as u32, height as u32);
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        let mut writer = encoder.write_header().ok()?;
        writer.write_image_data(&rgba).ok()?;
        writer.finish().ok()?;
    }
    Some((width as u32, height as u32, out))
}

#[allow(clippy::too_many_arguments)]
fn paint_sixel(
    pixels: &mut [u8],
    max_dim: usize,
    x: &mut usize,
    y: &mut usize,
    max_x: &mut usize,
    max_y: &mut usize,
    ch: u8,
    repeat: usize,
    color: (u8, u8, u8),
) {
    let mask = ch.saturating_sub(63);
    for _ in 0..repeat {
        if *x >= max_dim {
            break;
        }
        for bit in 0..6 {
            if mask & (1 << bit) != 0 && *y + bit < max_dim {
                let idx = ((*y + bit) * max_dim + *x) * 4;
                pixels[idx] = color.0;
                pixels[idx + 1] = color.1;
                pixels[idx + 2] = color.2;
                pixels[idx + 3] = 255;
                *max_y = (*max_y).max(*y + bit + 1);
            }
        }
        *x += 1;
        *max_x = (*max_x).max(*x);
    }
}
