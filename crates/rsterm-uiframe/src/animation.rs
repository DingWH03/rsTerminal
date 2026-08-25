//! Spring-based UI animation helpers.

/// Critically-damped spring toward a target value in 0..1 (or any range).
///
/// Note: this is exponential smoothing (not a full mass-spring simulation).
#[derive(Clone, Debug)]
pub struct Spring {
    pub current: f32,
    pub target: f32,
    pub speed: f32,
}

impl Spring {
    pub fn new(initial: f32) -> Self {
        Self {
            current: initial,
            target: initial,
            speed: 14.0,
        }
    }

    pub fn set_target(&mut self, target: f32) {
        self.target = target;
    }

    pub fn snap_to(&mut self, value: f32) {
        self.current = value;
        self.target = value;
    }

    /// Advance one frame; returns true if still animating.
    pub fn tick(&mut self, dt: f32) -> bool {
        let diff = self.target - self.current;
        if diff.abs() < 0.001 {
            self.current = self.target;
            return false;
        }
        let factor = 1.0 - (-self.speed * dt).exp();
        self.current += diff * factor;
        true
    }

    pub fn is_animating(&self) -> bool {
        (self.target - self.current).abs() >= 0.001
    }
}

pub fn ease_out_cubic(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    1.0 - (1.0 - t).powi(3)
}

/// Opacity spring for fade-in / fade-out (0 = hidden, 1 = fully visible).
#[derive(Clone, Debug)]
pub struct Fade {
    pub spring: Spring,
}

impl Default for Fade {
    fn default() -> Self {
        Self::hidden()
    }
}

impl Fade {
    pub fn hidden() -> Self {
        Self {
            spring: Spring::new(0.0),
        }
    }

    pub fn visible() -> Self {
        Self {
            spring: Spring::new(1.0),
        }
    }

    pub fn show(&mut self) {
        self.spring.set_target(1.0);
    }

    pub fn hide(&mut self) {
        self.spring.set_target(0.0);
    }

    pub fn snap_visible(&mut self) {
        self.spring.snap_to(1.0);
    }

    pub fn snap_hidden(&mut self) {
        self.spring.snap_to(0.0);
    }

    pub fn tick(&mut self, dt: f32) -> bool {
        self.spring.tick(dt)
    }

    pub fn opacity(&self) -> f32 {
        self.spring.current.clamp(0.0, 1.0)
    }

    pub fn is_visible(&self) -> bool {
        self.spring.current > 0.001 || self.spring.target > 0.5
    }
}

/// Horizontal slide offset in points (eased from a unit spring).
#[derive(Clone, Debug)]
pub struct SlideX {
    pub spring: Spring,
    pub max_offset: f32,
}

impl SlideX {
    pub fn new(max_offset: f32) -> Self {
        Self {
            spring: Spring::new(0.0),
            max_offset,
        }
    }

    pub fn set_unit_target(&mut self, unit: f32) {
        self.spring.set_target(unit.clamp(0.0, 1.0));
    }

    pub fn tick(&mut self, dt: f32) -> bool {
        self.spring.tick(dt)
    }

    /// Pixel offset after ease-out (0 at rest / target 0).
    pub fn offset(&self) -> f32 {
        ease_out_cubic(self.spring.current) * self.max_offset
    }

    pub fn unit(&self) -> f32 {
        self.spring.current
    }
}

/// Multiply a color's alpha by `opacity` (0..1).
pub fn with_opacity(color: egui::Color32, opacity: f32) -> egui::Color32 {
    let o = opacity.clamp(0.0, 1.0);
    let a = (f32::from(color.a()) * o).round() as u8;
    egui::Color32::from_rgba_unmultiplied(color.r(), color.g(), color.b(), a)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spring_converges() {
        let mut s = Spring::new(0.0);
        s.set_target(1.0);
        for _ in 0..120 {
            s.tick(1.0 / 60.0);
        }
        assert!((s.current - 1.0).abs() < 0.02);
    }

    #[test]
    fn fade_shows() {
        let mut f = Fade::hidden();
        f.show();
        for _ in 0..60 {
            f.tick(1.0 / 60.0);
        }
        assert!(f.opacity() > 0.9);
    }
}
