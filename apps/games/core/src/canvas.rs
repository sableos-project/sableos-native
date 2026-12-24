//! What a game draws, as a list of drawing steps the app's Qt view plays back.
//! Everything is in design units: the short side of the game's area is 360.

/// 0xAARRGGBB.
pub type Color = u32;

pub const WHITE: Color = 0xFFFF_FFFF;
pub const BLACK: Color = 0xFF00_0000;
pub const GOLD: Color = 0xFFFF_C72C;
pub const TEAL: Color = 0xFF2F_D0B5;
pub const CORAL: Color = 0xFFFF_7A6B;

/// `color` with its opacity set to `alpha`, 0 to 1.
pub fn fade(color: Color, alpha: f32) -> Color {
    let own = (color >> 24) as f32;
    let a = (own * alpha.clamp(0.0, 1.0)).round() as u32;
    (color & 0x00FF_FFFF) | (a << 24)
}

/// Between `a` and `b`, by `t` from 0 to 1.
pub fn mix(a: Color, b: Color, t: f32) -> Color {
    let t = t.clamp(0.0, 1.0);
    let part = |shift: u32| {
        let x = ((a >> shift) & 0xFF) as f32;
        let y = ((b >> shift) & 0xFF) as f32;
        ((x + (y - x) * t).round() as u32) << shift
    };
    part(24) | part(16) | part(8) | part(0)
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Rect {
    pub const fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self { x, y, w, h }
    }
    pub fn cx(&self) -> f32 {
        self.x + self.w / 2.0
    }
    pub fn cy(&self) -> f32 {
        self.y + self.h / 2.0
    }
    pub fn right(&self) -> f32 {
        self.x + self.w
    }
    pub fn bottom(&self) -> f32 {
        self.y + self.h
    }
    pub fn has(&self, x: f32, y: f32) -> bool {
        x >= self.x && x < self.right() && y >= self.y && y < self.bottom()
    }
    pub fn inset(&self, by: f32) -> Self {
        Self::new(
            self.x + by,
            self.y + by,
            self.w - by * 2.0,
            self.h - by * 2.0,
        )
    }
    /// The largest centred square.
    pub fn square(&self) -> Self {
        let side = self.w.min(self.h);
        Self::new(self.cx() - side / 2.0, self.cy() - side / 2.0, side, side)
    }
}

/// How a shape is coloured.
#[derive(Clone, Debug)]
pub enum Paint {
    Solid(Color),
    /// From one point to another, through (place, colour) stops.
    Linear([f32; 4], Vec<(f32, Color)>),
    /// Out from a centre: x, y, radius.
    Radial([f32; 3], Vec<(f32, Color)>),
}

impl From<Color> for Paint {
    fn from(color: Color) -> Self {
        Paint::Solid(color)
    }
}

impl Paint {
    /// Top to bottom, evenly through `colors`.
    pub fn down(y0: f32, y1: f32, colors: &[Color]) -> Self {
        Paint::Linear([0.0, y0, 0.0, y1], spread(colors))
    }
    pub fn line(x0: f32, y0: f32, x1: f32, y1: f32, colors: &[Color]) -> Self {
        Paint::Linear([x0, y0, x1, y1], spread(colors))
    }
    pub fn glow(x: f32, y: f32, r: f32, colors: &[Color]) -> Self {
        Paint::Radial([x, y, r], spread(colors))
    }
}

fn spread(colors: &[Color]) -> Vec<(f32, Color)> {
    let last = colors.len().saturating_sub(1).max(1) as f32;
    colors
        .iter()
        .enumerate()
        .map(|(i, c)| (i as f32 / last, *c))
        .collect()
}

/// A line's look. A width of 0 fills the shape instead.
#[derive(Clone, Copy, Debug, Default)]
pub struct Pen {
    pub width: f32,
    pub round: bool,
    pub dash: Option<(f32, f32)>,
}

pub const FILL: Pen = Pen {
    width: 0.0,
    round: false,
    dash: None,
};

pub const fn pen(width: f32) -> Pen {
    Pen {
        width,
        round: false,
        dash: None,
    }
}
pub const fn round_pen(width: f32) -> Pen {
    Pen {
        width,
        round: true,
        dash: None,
    }
}
pub const fn dashed(width: f32, on: f32, off: f32) -> Pen {
    Pen {
        width,
        round: false,
        dash: Some((on, off)),
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Align {
    Left,
    Centre,
    Right,
}

/// How text is set. Its height is centred on the y it is drawn at.
#[derive(Clone, Copy, Debug)]
pub struct Type {
    pub size: f32,
    pub bold: bool,
    pub color: Color,
    pub align: Align,
    /// Longer text is shortened with an ellipsis; 0 is any length.
    pub width: f32,
    pub spacing: f32,
    pub mono: bool,
}

pub const fn text(size: f32, color: Color) -> Type {
    Type {
        size,
        bold: false,
        color,
        align: Align::Left,
        width: 0.0,
        spacing: 0.0,
        mono: false,
    }
}

impl Type {
    pub const fn bold(mut self) -> Self {
        self.bold = true;
        self
    }
    pub const fn mono(mut self) -> Self {
        self.mono = true;
        self
    }
    pub const fn centre(mut self) -> Self {
        self.align = Align::Centre;
        self
    }
    pub const fn right(mut self) -> Self {
        self.align = Align::Right;
        self
    }
    pub const fn within(mut self, width: f32) -> Self {
        self.width = width;
        self
    }
    pub const fn spaced(mut self, by: f32) -> Self {
        self.spacing = by;
        self
    }
}

/// An outline built point by point.
#[derive(Clone, Debug, Default)]
pub struct Path {
    steps: Vec<(u32, [f32; 6])>,
}

impl Path {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn poly(points: &[(f32, f32)]) -> Self {
        let mut p = Self::new();
        for (i, (x, y)) in points.iter().enumerate() {
            if i == 0 {
                p.to(*x, *y);
            } else {
                p.line(*x, *y);
            }
        }
        p.close();
        p
    }
    pub fn to(&mut self, x: f32, y: f32) -> &mut Self {
        self.steps.push((0, [x, y, 0.0, 0.0, 0.0, 0.0]));
        self
    }
    pub fn line(&mut self, x: f32, y: f32) -> &mut Self {
        self.steps.push((1, [x, y, 0.0, 0.0, 0.0, 0.0]));
        self
    }
    pub fn quad(&mut self, cx: f32, cy: f32, x: f32, y: f32) -> &mut Self {
        self.steps.push((2, [cx, cy, x, y, 0.0, 0.0]));
        self
    }
    pub fn cubic(&mut self, ax: f32, ay: f32, bx: f32, by: f32, x: f32, y: f32) -> &mut Self {
        self.steps.push((3, [ax, ay, bx, by, x, y]));
        self
    }
    pub fn close(&mut self) -> &mut Self {
        self.steps.push((4, [0.0; 6]));
        self
    }
    /// An ellipse in the box, added as its own outline.
    pub fn oval(&mut self, r: Rect) -> &mut Self {
        self.steps.push((5, [r.x, r.y, r.w, r.h, 0.0, 0.0]));
        self
    }
}

/// The steps, as 32-bit little-endian words: a step's code, then what it takes.
/// `src/Playback.cpp` reads them back.
#[derive(Default)]
pub struct Canvas {
    pub out: Vec<u8>,
    pub w: f32,
    pub h: f32,
}

mod op {
    pub const RECT: u32 = 1;
    pub const OVAL: u32 = 2;
    pub const PATH: u32 = 3;
    pub const LINE: u32 = 4;
    pub const TEXT: u32 = 5;
    pub const SAVE: u32 = 6;
    pub const RESTORE: u32 = 7;
    pub const MOVE: u32 = 8;
    pub const SCALE: u32 = 9;
    pub const TURN: u32 = 10;
    pub const CLIP: u32 = 11;
    pub const OPACITY: u32 = 12;
    pub const IMAGE: u32 = 13;
    pub const ARC: u32 = 14;
    pub const PARAGRAPH: u32 = 15;
    pub const CLIP_PATH: u32 = 16;
    pub const ADD: u32 = 17;
    pub const MATRIX: u32 = 18;
    pub const RUN: u32 = 19;
}

impl Canvas {
    pub fn new(w: f32, h: f32) -> Self {
        Self {
            out: Vec::with_capacity(16 * 1024),
            w,
            h,
        }
    }
    pub fn area(&self) -> Rect {
        Rect::new(0.0, 0.0, self.w, self.h)
    }
    fn word(&mut self, v: u32) {
        self.out.extend_from_slice(&v.to_le_bytes());
    }
    fn num(&mut self, v: f32) {
        self.word(v.to_bits());
    }
    fn nums(&mut self, v: &[f32]) {
        for n in v {
            self.num(*n);
        }
    }
    fn string(&mut self, s: &str) {
        self.word(s.len() as u32);
        self.out.extend_from_slice(s.as_bytes());
        while self.out.len() & 3 != 0 {
            self.out.push(0);
        }
    }
    fn paint(&mut self, p: &Paint) {
        match p {
            Paint::Solid(c) => {
                self.word(0);
                self.word(*c);
            }
            Paint::Linear(at, stops) => {
                self.word(1);
                self.nums(at);
                self.stops(stops);
            }
            Paint::Radial(at, stops) => {
                self.word(2);
                self.nums(at);
                self.stops(stops);
            }
        }
    }
    fn stops(&mut self, stops: &[(f32, Color)]) {
        self.word(stops.len() as u32);
        for (at, c) in stops {
            self.num(*at);
            self.word(*c);
        }
    }
    fn pen(&mut self, p: Pen) {
        self.num(p.width);
        self.word(u32::from(p.round));
        let (on, off) = p.dash.unwrap_or((0.0, 0.0));
        self.num(on);
        self.num(off);
    }

    pub fn rect(&mut self, r: Rect, paint: impl Into<Paint>) {
        self.shape(r, 0.0, paint, FILL);
    }
    pub fn round(&mut self, r: Rect, radius: f32, paint: impl Into<Paint>) {
        self.shape(r, radius, paint, FILL);
    }
    /// A box with corners of `radius`, filled or outlined.
    pub fn shape(&mut self, r: Rect, radius: f32, paint: impl Into<Paint>, pen: Pen) {
        self.word(op::RECT);
        self.nums(&[r.x, r.y, r.w, r.h, radius]);
        self.paint(&paint.into());
        self.pen(pen);
    }
    /// An outline drawn just inside the box.
    pub fn frame(&mut self, r: Rect, radius: f32, color: Color, width: f32) {
        self.shape(r.inset(width / 2.0), radius, color, pen(width));
    }
    pub fn circle(&mut self, x: f32, y: f32, r: f32, paint: impl Into<Paint>) {
        self.oval(Rect::new(x - r, y - r, r * 2.0, r * 2.0), paint, FILL);
    }
    pub fn ring(&mut self, x: f32, y: f32, r: f32, color: Color, width: f32) {
        self.oval(Rect::new(x - r, y - r, r * 2.0, r * 2.0), color, pen(width));
    }
    pub fn oval(&mut self, r: Rect, paint: impl Into<Paint>, pen: Pen) {
        self.word(op::OVAL);
        self.nums(&[r.x, r.y, r.w, r.h]);
        self.paint(&paint.into());
        self.pen(pen);
    }
    /// Part of an ellipse, in degrees clockwise from the right; `pie` joins its
    /// ends to the centre.
    pub fn arc(
        &mut self,
        r: Rect,
        from: f32,
        sweep: f32,
        pie: bool,
        paint: impl Into<Paint>,
        pen: Pen,
    ) {
        self.word(op::ARC);
        self.nums(&[r.x, r.y, r.w, r.h, from, sweep]);
        self.word(u32::from(pie));
        self.paint(&paint.into());
        self.pen(pen);
    }
    fn steps(&mut self, path: &Path) {
        self.word(path.steps.len() as u32);
        for (kind, at) in &path.steps {
            self.word(*kind);
            let n = match kind {
                0 | 1 => 2,
                2 | 5 => 4,
                3 => 6,
                _ => 0,
            };
            self.nums(&at[..n]);
        }
    }
    pub fn path(&mut self, path: &Path, paint: impl Into<Paint>, pen: Pen) {
        self.word(op::PATH);
        self.steps(path);
        self.paint(&paint.into());
        self.pen(pen);
    }
    pub fn poly(&mut self, points: &[(f32, f32)], paint: impl Into<Paint>) {
        self.path(&Path::poly(points), paint, FILL);
    }
    pub fn line(&mut self, x0: f32, y0: f32, x1: f32, y1: f32, color: Color, pen: Pen) {
        self.word(op::LINE);
        self.nums(&[x0, y0, x1, y1]);
        self.word(color);
        self.pen(pen);
    }
    pub fn text(&mut self, s: &str, x: f32, y: f32, t: Type) {
        if s.is_empty() {
            return;
        }
        self.word(op::TEXT);
        self.nums(&[x, y, t.size, t.width, t.spacing]);
        self.word(u32::from(t.bold) | u32::from(t.mono) << 1);
        self.word(t.align as u32);
        self.word(t.color);
        self.string(s);
    }
    /// Texts one after another, `gap` apart; what passes `width` is cut short.
    pub fn run(&mut self, parts: &[(&str, Type)], x: f32, y: f32, width: f32, gap: f32) {
        self.word(op::RUN);
        self.nums(&[x, y, width, gap]);
        self.word(parts.len() as u32);
        for (s, t) in parts {
            self.nums(&[t.size, t.spacing]);
            self.word(u32::from(t.bold));
            self.word(t.color);
            self.string(s);
        }
    }
    /// Wrapped text, from the top of the box.
    pub fn paragraph(&mut self, s: &str, r: Rect, t: Type) {
        self.word(op::PARAGRAPH);
        self.nums(&[r.x, r.y, r.w, r.h, t.size]);
        self.word(u32::from(t.bold));
        self.word(t.align as u32);
        self.word(t.color);
        self.string(s);
    }
    /// Part of a picture (`from`, in its pixels; empty is all of it) in a box.
    pub fn image(&mut self, name: &str, from: Rect, to: Rect, alpha: f32) {
        self.word(op::IMAGE);
        self.nums(&[
            from.x, from.y, from.w, from.h, to.x, to.y, to.w, to.h, alpha,
        ]);
        self.string(name);
    }

    /// Whatever `f` draws, with the changes it makes to the canvas undone after.
    pub fn keep(&mut self, f: impl FnOnce(&mut Self)) {
        self.word(op::SAVE);
        f(self);
        self.word(op::RESTORE);
    }
    pub fn save(&mut self) {
        self.word(op::SAVE);
    }
    pub fn restore(&mut self) {
        self.word(op::RESTORE);
    }
    pub fn shift(&mut self, x: f32, y: f32) {
        self.word(op::MOVE);
        self.nums(&[x, y]);
    }
    pub fn scale(&mut self, x: f32, y: f32) {
        self.word(op::SCALE);
        self.nums(&[x, y]);
    }
    pub fn scale_at(&mut self, x: f32, y: f32, cx: f32, cy: f32) {
        self.shift(cx, cy);
        self.scale(x, y);
        self.shift(-cx, -cy);
    }
    /// Clockwise, in degrees, about a point.
    pub fn turn(&mut self, degrees: f32, cx: f32, cy: f32) {
        self.word(op::TURN);
        self.nums(&[degrees, cx, cy]);
    }
    /// x' = a x + c y + e, y' = b x + d y + f.
    pub fn matrix(&mut self, m: [f32; 6]) {
        self.word(op::MATRIX);
        self.nums(&m);
    }
    pub fn clip(&mut self, r: Rect) {
        self.word(op::CLIP);
        self.nums(&[r.x, r.y, r.w, r.h]);
    }
    pub fn clip_path(&mut self, path: &Path) {
        self.word(op::CLIP_PATH);
        self.steps(path);
    }
    pub fn opacity(&mut self, alpha: f32) {
        self.word(op::OPACITY);
        self.num(alpha);
    }
    /// Until the next restore, colours add to what is under them.
    pub fn lighten(&mut self) {
        self.word(op::ADD);
    }

    // The marks games share, drawn rather than typed: no font need have them.

    pub fn star(&mut self, x: f32, y: f32, r: f32, color: Color, filled: bool) {
        let points: Vec<_> = (0..10)
            .map(|i| {
                let a = (i as f32 * 36.0 - 90.0).to_radians();
                let d = if i % 2 == 0 { r } else { r * 0.42 };
                (x + d * a.cos(), y + d * a.sin())
            })
            .collect();
        let pen = if filled { FILL } else { pen(r * 0.16) };
        self.path(&Path::poly(&points), color, pen);
    }
    /// `won` filled stars out of `of`, from the left.
    pub fn stars(&mut self, x: f32, y: f32, r: f32, won: usize, of: usize, color: Color) {
        for i in 0..of {
            self.star(x + r + i as f32 * r * 2.3, y, r, color, i < won);
        }
    }
    pub fn heart(&mut self, x: f32, y: f32, r: f32, color: Color) {
        let mut p = Path::new();
        p.to(x, y + r)
            .cubic(
                x - r * 1.9,
                y - r * 0.2,
                x - r * 0.9,
                y - r * 1.3,
                x,
                y - r * 0.45,
            )
            .cubic(x + r * 0.9, y - r * 1.3, x + r * 1.9, y - r * 0.2, x, y + r)
            .close();
        self.path(&p, color, FILL);
    }
    /// A suit's mark: 0 spades, 1 hearts, 2 diamonds, 3 clubs.
    pub fn suit(&mut self, suit: u8, x: f32, y: f32, r: f32, color: Color) {
        let stem = [
            (x, y + r * 0.1),
            (x + r * 0.42, y + r),
            (x - r * 0.42, y + r),
        ];
        match suit {
            0 => {
                let mut p = Path::new();
                p.to(x, y - r)
                    .cubic(
                        x + r * 0.4,
                        y - r * 0.4,
                        x + r * 1.05,
                        y - r * 0.05,
                        x + r * 0.88,
                        y + r * 0.42,
                    )
                    .cubic(
                        x + r * 0.7,
                        y + r * 0.8,
                        x + r * 0.2,
                        y + r * 0.7,
                        x,
                        y + r * 0.35,
                    )
                    .cubic(
                        x - r * 0.2,
                        y + r * 0.7,
                        x - r * 0.7,
                        y + r * 0.8,
                        x - r * 0.88,
                        y + r * 0.42,
                    )
                    .cubic(
                        x - r * 1.05,
                        y - r * 0.05,
                        x - r * 0.4,
                        y - r * 0.4,
                        x,
                        y - r,
                    )
                    .close();
                self.path(&p, color, FILL);
                self.poly(&stem, color);
            }
            1 => self.heart(x, y, r * 0.92, color),
            2 => self.poly(
                &[(x, y - r), (x + r * 0.76, y), (x, y + r), (x - r * 0.76, y)],
                color,
            ),
            _ => {
                self.circle(x, y - r * 0.5, r * 0.46, color);
                self.circle(x - r * 0.5, y + r * 0.2, r * 0.46, color);
                self.circle(x + r * 0.5, y + r * 0.2, r * 0.46, color);
                self.poly(&stem, color);
            }
        }
    }
}
