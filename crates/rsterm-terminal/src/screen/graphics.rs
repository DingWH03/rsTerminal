//! Terminal graphics protocols (Sixel, Kitty graphics APC, iTerm2 OSC 1337).

use super::osc::decode_base64;
use super::*;

const MAX_IMAGE_BYTES: usize = 1_500_000;
const MAX_TOTAL_IMAGE_BYTES: usize = 2_000_000;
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
        let mut action: Option<String> = None;
        let mut format: Option<u32> = None;
        let mut id = 1u32;
        let mut columns: Option<usize> = None;
        let mut rows: Option<usize> = None;
        let mut more = false;
        let mut quiet: Option<u32> = None;
        for pair in control.split(',') {
            let Some((key, value)) = pair.split_once('=') else {
                continue;
            };
            match key {
                "a" => action = Some(value.to_string()),
                "f" => format = value.parse().ok(),
                "i" => id = value.parse().unwrap_or(1),
                "c" => columns = value.parse::<usize>().ok().filter(|v| *v > 0),
                "r" => rows = value.parse::<usize>().ok().filter(|v| *v > 0),
                "m" => more = value == "1",
                "q" => quiet = value.parse().ok(),
                _ => {}
            }
        }
        let respond = |screen: &mut Screen, ok: bool, effective_quiet: u32| {
            if ok && effective_quiet >= 1 {
                return;
            }
            if !ok && effective_quiet >= 2 {
                return;
            }
            let msg = if ok { "OK" } else { "EINVAL" };
            let reply = format!("\x1b_Gi={id};{msg}\x1b\\");
            screen
                .outgoing
                .push(TermEvent::Response(reply.into_bytes()));
        };
        let action = action.unwrap_or_else(|| "t".to_string());
        let format = format.unwrap_or(100);
        let effective_quiet = quiet.unwrap_or(0);
        if action == "t" || action == "T" {
            if format != 100 {
                respond(self, false, effective_quiet);
                return;
            }
            let Some(encoded) = encoded else {
                respond(self, false, effective_quiet);
                return;
            };
            let max_encoded = MAX_IMAGE_BYTES.div_ceil(3) * 4 + 8;
            if encoded.len() > max_encoded {
                respond(self, false, effective_quiet);
                return;
            }
            if self.kitty_chunks.len() >= 8 && !self.kitty_chunks.contains_key(&id) {
                // Bound the number of concurrent chunked transfers.
                if let Some(remove_id) = self.kitty_chunks.keys().next().copied() {
                    self.kitty_chunks.remove(&remove_id);
                }
            }
            let pending = self.kitty_chunks.entry(id).or_insert_with(|| KittyChunk {
                action: action.clone(),
                quiet: effective_quiet,
                columns,
                rows,
                ..KittyChunk::default()
            });
            if pending.action.is_empty() {
                pending.action = action.clone();
            }
            if columns.is_some() {
                pending.columns = columns;
            }
            if rows.is_some() {
                pending.rows = rows;
            }
            if quiet.is_some() {
                pending.quiet = effective_quiet;
            }
            if pending.data.len() + encoded.len() > max_encoded {
                self.kitty_chunks.remove(&id);
                respond(self, false, effective_quiet);
                return;
            }
            pending.data.push_str(encoded);
            if more {
                return;
            }
            let pending = self.kitty_chunks.remove(&id).unwrap_or_default();
            let effective_action = if pending.action.is_empty() {
                action
            } else {
                pending.action
            };
            let effective_columns = pending.columns.or(columns);
            let effective_rows = pending.rows.or(rows);
            let effective_quiet = pending.quiet;
            let Some(bytes) = decode_base64(&pending.data) else {
                respond(self, false, effective_quiet);
                return;
            };
            if bytes.len() > MAX_IMAGE_BYTES {
                respond(self, false, effective_quiet);
                return;
            }
            let Some((w, h)) = png_dimensions(&bytes) else {
                respond(self, false, effective_quiet);
                return;
            };
            if self.kitty_images.len() >= 8
                && !self.kitty_images.contains_key(&id)
                && let Some(first) = self.kitty_images.keys().next().copied()
            {
                self.kitty_images.remove(&first);
            }
            self.kitty_images.insert(id, bytes.clone());
            if effective_action == "T" {
                self.screen_images
                    .retain(|image| image.kitty_id != Some(id));
                self.place_image_png(bytes, w, h, effective_columns, effective_rows, Some(id));
            }
            respond(self, true, effective_quiet);
            return;
        }
        match action.as_str() {
            "p" => {
                let Some(bytes) = self.kitty_images.get(&id).cloned() else {
                    respond(self, false, effective_quiet);
                    return;
                };
                let Some((w, h)) = png_dimensions(&bytes) else {
                    respond(self, false, effective_quiet);
                    return;
                };
                self.screen_images
                    .retain(|image| image.kitty_id != Some(id));
                self.place_image_png(bytes, w, h, columns, rows, Some(id));
                respond(self, true, effective_quiet);
            }
            "d" => {
                if id == 0 {
                    self.kitty_images.clear();
                    self.kitty_chunks.clear();
                    self.screen_images.retain(|image| image.kitty_id.is_none());
                } else {
                    self.kitty_images.remove(&id);
                    self.kitty_chunks.remove(&id);
                    self.screen_images
                        .retain(|image| image.kitty_id != Some(id));
                }
                respond(self, true, effective_quiet);
            }
            _ => respond(self, false, effective_quiet),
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
        while !self.screen_images.is_empty()
            && (self.screen_images.len() >= MAX_IMAGES
                || self
                    .screen_images
                    .iter()
                    .map(|image| image.png.len())
                    .sum::<usize>()
                    + png.len()
                    > MAX_TOTAL_IMAGE_BYTES)
        {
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
        self.screen_images.retain_mut(|image| {
            if image.row >= rows || image.col >= cols {
                return false;
            }
            image.cols = image.cols.min(cols - image.col);
            image.rows = image.rows.min(rows - image.row);
            image.cols > 0 && image.rows > 0
        });
    }

    pub(super) fn scroll_images_up_in_region(&mut self, n: usize) {
        let top = self.scroll_top.min(self.rows.saturating_sub(1));
        let bottom = self.scroll_bottom.min(self.rows.saturating_sub(1));
        self.screen_images.retain_mut(|image| {
            if image.row < top || image.row > bottom {
                return true;
            }
            if image.row < top.saturating_add(n) {
                false
            } else {
                image.row -= n;
                true
            }
        });
    }

    pub(super) fn scroll_images_down_in_region(&mut self, n: usize) {
        let top = self.scroll_top.min(self.rows.saturating_sub(1));
        let bottom = self.scroll_bottom.min(self.rows.saturating_sub(1));
        self.screen_images.retain_mut(|image| {
            if image.row < top || image.row > bottom {
                return true;
            }
            image.row = image.row.saturating_add(n);
            image.row <= bottom
        });
    }

    pub(super) fn insert_lines_images(&mut self, at_row: usize, n: usize) {
        let bottom = self.scroll_bottom.min(self.rows.saturating_sub(1));
        self.screen_images.retain_mut(|image| {
            if image.row < at_row || image.row > bottom {
                return true;
            }
            image.row = image.row.saturating_add(n);
            image.row <= bottom
        });
    }

    pub(super) fn delete_lines_images(&mut self, at_row: usize, n: usize) {
        let bottom = self.scroll_bottom.min(self.rows.saturating_sub(1));
        self.screen_images.retain_mut(|image| {
            if image.row < at_row || image.row > bottom {
                return true;
            }
            if image.row < at_row.saturating_add(n) {
                false
            } else {
                image.row -= n;
                true
            }
        });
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

fn read_sixel_num(bytes: &[u8], i: &mut usize) -> Option<i64> {
    let start = *i;
    while *i < bytes.len() && bytes[*i].is_ascii_digit() {
        *i += 1;
    }
    if *i == start {
        return None;
    }
    std::str::from_utf8(&bytes[start..*i]).ok()?.parse().ok()
}

fn declared_sixel_size(bytes: &[u8]) -> Option<(usize, usize)> {
    let pos = bytes.iter().position(|byte| *byte == b'"')?;
    let mut i = pos + 1;
    let _pan = read_sixel_num(bytes, &mut i);
    if bytes.get(i) == Some(&b';') {
        i += 1;
    }
    let _pad = read_sixel_num(bytes, &mut i);
    if bytes.get(i) == Some(&b';') {
        i += 1;
    }
    let w = read_sixel_num(bytes, &mut i)?.clamp(1, MAX_DIMENSION as i64) as usize;
    if bytes.get(i) == Some(&b';') {
        i += 1;
    }
    let h = read_sixel_num(bytes, &mut i)?.clamp(1, MAX_DIMENSION as i64) as usize;
    (w.saturating_mul(h) <= MAX_PIXELS).then_some((w, h))
}

fn hls_to_rgb(hue: i64, lightness: i64, saturation: i64) -> (u8, u8, u8) {
    let h = (hue.rem_euclid(360) as f32) / 360.0;
    let l = (lightness.clamp(0, 100) as f32) / 100.0;
    let s = (saturation.clamp(0, 100) as f32) / 100.0;
    if s == 0.0 {
        let v = (l * 255.0).round() as u8;
        return (v, v, v);
    }
    let q = if l < 0.5 {
        l * (1.0 + s)
    } else {
        l + s - l * s
    };
    let p = 2.0 * l - q;
    let hue_to_rgb = |mut t: f32| {
        if t < 0.0 {
            t += 1.0;
        }
        if t > 1.0 {
            t -= 1.0;
        }
        if t < 1.0 / 6.0 {
            p + (q - p) * 6.0 * t
        } else if t < 0.5 {
            q
        } else if t < 2.0 / 3.0 {
            p + (q - p) * (2.0 / 3.0 - t) * 6.0
        } else {
            p
        }
    };
    let to_u8 = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
    (
        to_u8(hue_to_rgb(h + 1.0 / 3.0)),
        to_u8(hue_to_rgb(h)),
        to_u8(hue_to_rgb(h - 1.0 / 3.0)),
    )
}

fn decode_sixel(payload: &str) -> Option<(u32, u32, Vec<u8>)> {
    let bytes = payload.as_bytes();
    let declared = declared_sixel_size(bytes);
    let max_dim = MAX_DIMENSION as usize;
    let (canvas_w, canvas_h) = declared.unwrap_or((max_dim, max_dim));
    let mut pixels = vec![0u8; canvas_w * canvas_h * 4];
    let mut palette = vec![(0u8, 0u8, 0u8); 256];
    palette[0] = (0, 0, 0);
    let mut current_color = 0usize;
    let mut x = 0usize;
    let mut y = 0usize;
    let mut max_x = 0usize;
    let mut max_y = 0usize;
    let mut i = 0usize;
    while i < bytes.len() {
        match bytes[i] {
            b'"' => {
                i += 1;
                let _pan = read_sixel_num(bytes, &mut i);
                if i < bytes.len() && bytes[i] == b';' {
                    i += 1;
                }
                let _pad = read_sixel_num(bytes, &mut i);
                if i < bytes.len() && bytes[i] == b';' {
                    i += 1;
                }
                let _w = read_sixel_num(bytes, &mut i).unwrap_or(0);
                if i < bytes.len() && bytes[i] == b';' {
                    i += 1;
                }
                let _h = read_sixel_num(bytes, &mut i).unwrap_or(0);
            }
            b'#' => {
                i += 1;
                let Some(color) = read_sixel_num(bytes, &mut i) else {
                    continue;
                };
                current_color = color.clamp(0, 255) as usize;
                if i < bytes.len() && bytes[i] == b';' {
                    i += 1;
                    let Some(mode) = read_sixel_num(bytes, &mut i) else {
                        continue;
                    };
                    if mode == 2 || mode == 1 {
                        let mut vals = [0i64; 3];
                        for val in &mut vals {
                            if i < bytes.len() && bytes[i] == b';' {
                                i += 1;
                            }
                            *val = read_sixel_num(bytes, &mut i).unwrap_or(0);
                        }
                        palette[current_color] = if mode == 2 {
                            (
                                ((vals[0].clamp(0, 100) * 255) / 100) as u8,
                                ((vals[1].clamp(0, 100) * 255) / 100) as u8,
                                ((vals[2].clamp(0, 100) * 255) / 100) as u8,
                            )
                        } else {
                            hls_to_rgb(vals[0], vals[1], vals[2])
                        };
                    }
                }
            }
            b'!' => {
                i += 1;
                let repeat = read_sixel_num(bytes, &mut i).unwrap_or(1).clamp(1, 64) as usize;
                if i >= bytes.len() {
                    break;
                }
                let ch = bytes[i];
                if (b'?'..=b'~').contains(&ch) {
                    paint_sixel(
                        &mut pixels,
                        canvas_w,
                        canvas_h,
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
                i += 1;
            }
            b'?'..=b'~' => {
                let ch = bytes[i];
                paint_sixel(
                    &mut pixels,
                    canvas_w,
                    canvas_h,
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
    let (width, height) = if let Some((w, h)) = declared {
        (w, h)
    } else {
        (max_x.min(canvas_w).max(1), max_y.min(canvas_h).max(1))
    };
    if width == 0 || height == 0 || width > canvas_w || height > canvas_h {
        return None;
    }
    let mut rgba = vec![0u8; width * height * 4];
    for row in 0..height {
        let src = &pixels[row * canvas_w * 4..(row * canvas_w + width) * 4];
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
    width: usize,
    height: usize,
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
        if *x >= width {
            break;
        }
        for bit in 0..6 {
            let py = *y + bit;
            if mask & (1 << bit) != 0 && py < height {
                let idx = (py * width + *x) * 4;
                pixels[idx] = color.0;
                pixels[idx + 1] = color.1;
                pixels[idx + 2] = color.2;
                pixels[idx + 3] = 255;
                *max_y = (*max_y).max(py + 1);
            }
        }
        *x += 1;
        *max_x = (*max_x).max(*x);
    }
}
