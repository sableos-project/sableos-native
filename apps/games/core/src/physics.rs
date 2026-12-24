//! A small world of boxes and balls that fall, stack and hit each other: what
//! Bitter Melons is played in. Contacts are solved by sequential impulses.

use std::f32::consts::{PI, TAU};

pub type V = (f32, f32);

fn add(a: V, b: V) -> V {
    (a.0 + b.0, a.1 + b.1)
}
fn sub(a: V, b: V) -> V {
    (a.0 - b.0, a.1 - b.1)
}
fn mul(a: V, k: f32) -> V {
    (a.0 * k, a.1 * k)
}
fn dot(a: V, b: V) -> f32 {
    a.0 * b.0 + a.1 * b.1
}
fn cross(a: V, b: V) -> f32 {
    a.0 * b.1 - a.1 * b.0
}
/// A spin times an arm: how fast its end goes.
fn spin(w: f32, r: V) -> V {
    (-w * r.1, w * r.0)
}
fn turn(v: V, a: f32) -> V {
    let (s, c) = a.sin_cos();
    (v.0 * c - v.1 * s, v.0 * s + v.1 * c)
}

#[derive(Clone, Copy, Debug)]
pub enum Shape {
    /// Half its width and height.
    Box(f32, f32),
    Ball(f32),
    /// A thin ring that only balls hit: its radius, and the gap's middle and
    /// width in radians.
    Ring(f32, f32, f32),
}

#[derive(Clone, Debug)]
pub struct Body {
    pub shape: Shape,
    pub at: V,
    pub angle: f32,
    pub speed: V,
    pub spin: f32,
    pub friction: f32,
    pub bounce: f32,
    /// What slows a rolling ball.
    pub drag: f32,
    /// Falls and is pushed; otherwise it stays, or turns as it was set to.
    pub free: bool,
    /// A ring stops only what is thrown.
    pub thrown: bool,
    density: f32,
    light: f32,
    ease: f32,
    // The push out of what it is in, which adds no speed.
    out: V,
    out_spin: f32,
}

impl Body {
    pub fn new(shape: Shape, at: V, density: f32) -> Self {
        let mut body = Self {
            shape,
            at,
            angle: 0.0,
            speed: (0.0, 0.0),
            spin: 0.0,
            friction: 0.7,
            bounce: 0.05,
            drag: 0.0,
            free: density > 0.0,
            thrown: false,
            density,
            light: 0.0,
            ease: 0.0,
            out: (0.0, 0.0),
            out_spin: 0.0,
        };
        body.weigh();
        body
    }
    pub fn mass(&self) -> f32 {
        let area = match self.shape {
            Shape::Box(w, h) => w * h * 4.0,
            Shape::Ball(r) => PI * r * r,
            Shape::Ring(..) => 0.0,
        };
        area * self.density
    }
    fn weigh(&mut self) {
        let mass = self.mass();
        let inertia = mass
            * match self.shape {
                Shape::Box(w, h) => (w * w + h * h) / 3.0,
                Shape::Ball(r) => r * r / 2.0,
                Shape::Ring(..) => 0.0,
            };
        let over = |m: f32| if m > 0.0 { 1.0 / m } else { 0.0 };
        (self.light, self.ease) = if self.free {
            (over(mass), over(inertia))
        } else {
            (0.0, 0.0)
        };
    }
    /// Lets go of a body that hung still, this many times as heavy.
    pub fn release(&mut self, heavier: f32) {
        self.density *= heavier;
        self.free = true;
        self.weigh();
    }
    /// Holds it where it is.
    pub fn hold(&mut self) {
        self.free = false;
        self.weigh();
    }
    pub fn quick(&self) -> f32 {
        self.speed.0.hypot(self.speed.1)
    }
    fn push(&mut self, by: V, arm: V) {
        self.speed = add(self.speed, mul(by, self.light));
        self.spin += cross(arm, by) * self.ease;
    }
    fn push_out(&mut self, by: V, arm: V) {
        self.out = add(self.out, mul(by, self.light));
        self.out_spin += cross(arm, by) * self.ease;
    }
    fn speed_at(&self, arm: V) -> V {
        add(self.speed, spin(self.spin, arm))
    }
    fn reach(&self) -> f32 {
        match self.shape {
            Shape::Box(w, h) => w.hypot(h),
            Shape::Ball(r) | Shape::Ring(r, ..) => r,
        }
    }
    fn corners(&self, w: f32, h: f32) -> [V; 4] {
        let (s, c) = self.angle.sin_cos();
        [(-w, -h), (w, -h), (w, h), (-w, h)]
            .map(|(x, y)| add(self.at, (x * c - y * s, x * s + y * c)))
    }
}

/// Where two bodies touch: how deep, and what has been pushed there so far.
#[derive(Clone, Copy, Default)]
struct Point {
    at: V,
    deep: f32,
    /// The same corner from step to step has the same name.
    name: u8,
    push: f32,
    rub: f32,
    out: f32,
    rebound: f32,
}

struct Touch {
    a: usize,
    b: usize,
    /// From a to b.
    normal: V,
    points: Vec<Point>,
    /// How fast the two came together.
    closing: f32,
}

/// Two bodies that hit, how fast they came together and how hard.
#[derive(Clone, Copy, Debug)]
pub struct Hit {
    pub a: usize,
    pub b: usize,
    pub closing: f32,
    pub force: f32,
}

pub struct Physics {
    pub gravity: f32,
    /// Bodies keep their number; None is one that was taken out.
    pub bodies: Vec<Option<Body>>,
    touches: Vec<Touch>,
}

const PARTS: u32 = 4;
const ROUNDS: usize = 10;
/// Bodies may be this deep in each other, so that a contact lasts.
const SLOP: f32 = 0.01;
/// Slower than this nothing bounces.
const BOUNCES: f32 = 1.0;
const RING_WIDE: f32 = 0.08;

impl Physics {
    pub fn new(gravity: f32) -> Self {
        Self {
            gravity,
            bodies: Vec::new(),
            touches: Vec::new(),
        }
    }
    pub fn put(&mut self, body: Body) -> usize {
        self.bodies.push(Some(body));
        self.bodies.len() - 1
    }
    pub fn get(&self, id: usize) -> Option<&Body> {
        self.bodies.get(id)?.as_ref()
    }
    pub fn get_mut(&mut self, id: usize) -> Option<&mut Body> {
        self.bodies.get_mut(id)?.as_mut()
    }
    pub fn take(&mut self, id: usize) {
        if let Some(body) = self.bodies.get_mut(id) {
            *body = None;
        }
    }

    /// Moves everything on, and says what hit what faster than `least`.
    pub fn step(&mut self, dt: f32, least: f32, hits: &mut Vec<Hit>) {
        let h = dt / PARTS as f32;
        for _ in 0..PARTS {
            self.part(h);
            hits.extend(
                self.touches
                    .iter()
                    .filter(|t| t.closing > least)
                    .map(|t| Hit {
                        a: t.a,
                        b: t.b,
                        closing: t.closing,
                        force: t.points.iter().map(|p| p.push).sum(),
                    }),
            );
        }
    }
    fn part(&mut self, h: f32) {
        for body in self.bodies.iter_mut().flatten().filter(|b| b.free) {
            body.speed.1 -= self.gravity * h;
            body.spin *= 1.0 / (1.0 + body.drag * h);
        }
        self.meet();
        self.solve(h);
        for body in self.bodies.iter_mut().flatten() {
            body.at = add(body.at, mul(add(body.speed, body.out), h));
            body.angle += (body.spin + body.out_spin) * h;
            body.out = (0.0, 0.0);
            body.out_spin = 0.0;
        }
    }
    /// Finds what touches, and remembers the pushes of the last step.
    fn meet(&mut self) {
        let old = std::mem::take(&mut self.touches);
        for a in 0..self.bodies.len() {
            for b in a + 1..self.bodies.len() {
                let (Some(one), Some(two)) = (&self.bodies[a], &self.bodies[b]) else {
                    continue;
                };
                if !one.free && !two.free {
                    continue;
                }
                let (dx, dy) = sub(one.at, two.at);
                let far = one.reach() + two.reach();
                if dx * dx + dy * dy > far * far {
                    continue;
                }
                let Some((normal, mut points)) = touch(one, two) else {
                    continue;
                };
                let was = old.iter().find(|t| t.a == a && t.b == b);
                for p in &mut points {
                    let same = |q: &&Point| q.name == p.name;
                    if let Some(q) = was.and_then(|t| t.points.iter().find(same)) {
                        (p.push, p.rub) = (q.push, q.rub);
                    }
                }
                self.touches.push(Touch {
                    a,
                    b,
                    normal,
                    points,
                    closing: 0.0,
                });
            }
        }
    }
    fn solve(&mut self, h: f32) {
        let mut touches = std::mem::take(&mut self.touches);
        for t in &mut touches {
            self.with(t, |a, b, t, bounce, _| {
                for p in &mut t.points {
                    let (ra, rb) = (sub(p.at, a.at), sub(p.at, b.at));
                    let v = sub(b.speed_at(rb), a.speed_at(ra));
                    let closing = -dot(v, t.normal);
                    t.closing = t.closing.max(closing);
                    p.rebound = if closing > BOUNCES {
                        closing * bounce
                    } else {
                        0.0
                    };
                }
            });
        }
        // What held last time most likely holds now.
        for t in &mut touches {
            self.with(t, |a, b, t, _, _| {
                let along = (-t.normal.1, t.normal.0);
                for p in &t.points {
                    let by = add(mul(t.normal, p.push), mul(along, p.rub));
                    a.push(mul(by, -1.0), sub(p.at, a.at));
                    b.push(by, sub(p.at, b.at));
                }
            });
        }
        for _ in 0..ROUNDS {
            for t in &mut touches {
                self.with(t, |a, b, t, _, friction| {
                    for p in &mut t.points {
                        press(a, b, t.normal, p, friction, h);
                    }
                });
            }
        }
        self.touches = touches;
    }
    /// Runs `f` with both bodies of a touch, and how they bounce and rub.
    fn with(&mut self, t: &mut Touch, f: impl FnOnce(&mut Body, &mut Body, &mut Touch, f32, f32)) {
        let (low, high) = self.bodies.split_at_mut(t.b);
        if let (Some(a), Some(b)) = (&mut low[t.a], &mut high[0]) {
            let bounce = a.bounce.max(b.bounce);
            let friction = (a.friction * b.friction).sqrt();
            f(a, b, t, bounce, friction);
        }
    }
}

/// One point of one touch: rub, press apart, and push out of each other.
fn press(a: &mut Body, b: &mut Body, normal: V, p: &mut Point, friction: f32, h: f32) {
    let (ra, rb) = (sub(p.at, a.at), sub(p.at, b.at));
    let weight = |n: V| {
        let (ca, cb) = (cross(ra, n), cross(rb, n));
        let k = a.light + b.light + ca * ca * a.ease + cb * cb * b.ease;
        1.0 / k.max(1e-9)
    };
    let along = (-normal.1, normal.0);
    let (heavy, heavy_along) = (weight(normal), weight(along));

    let v = sub(b.speed_at(rb), a.speed_at(ra));
    let most = friction * p.push;
    let rub = (p.rub - dot(v, along) * heavy_along).clamp(-most, most);
    let by = mul(along, rub - p.rub);
    p.rub = rub;
    a.push(mul(by, -1.0), ra);
    b.push(by, rb);

    let v = sub(b.speed_at(rb), a.speed_at(ra));
    let push = (p.push + (p.rebound - dot(v, normal)) * heavy).max(0.0);
    let by = mul(normal, push - p.push);
    p.push = push;
    a.push(mul(by, -1.0), ra);
    b.push(by, rb);

    let v = sub(
        add(b.out, spin(b.out_spin, rb)),
        add(a.out, spin(a.out_spin, ra)),
    );
    let apart = ((p.deep - SLOP).max(0.0) * 0.1 / h).min(6.0);
    let out = (p.out + (apart - dot(v, normal)) * heavy).max(0.0);
    let by = mul(normal, out - p.out);
    p.out = out;
    a.push_out(mul(by, -1.0), ra);
    b.push_out(by, rb);
}

type Contact = Option<(V, Vec<Point>)>;

fn touch(a: &Body, b: &Body) -> Contact {
    let back = |c: Contact| c.map(|(n, p)| (mul(n, -1.0), p));
    match (a.shape, b.shape) {
        (Shape::Box(..), Shape::Box(..)) => boxes(a, b),
        (Shape::Box(w, h), Shape::Ball(r)) => box_ball(a, (w, h), b.at, r),
        (Shape::Ball(r), Shape::Box(w, h)) => back(box_ball(b, (w, h), a.at, r)),
        (Shape::Ball(r), Shape::Ball(s)) => balls(a.at, r, b.at, s),
        (Shape::Ring(..), Shape::Ball(r)) if b.thrown => ring_ball(a, b.at, r),
        (Shape::Ball(r), Shape::Ring(..)) if a.thrown => back(ring_ball(b, a.at, r)),
        _ => None,
    }
}

fn balls(a: V, r: f32, b: V, s: f32) -> Contact {
    let d = sub(b, a);
    let far = d.0.hypot(d.1);
    if far >= r + s {
        return None;
    }
    let normal = if far > 1e-4 {
        mul(d, 1.0 / far)
    } else {
        (0.0, 1.0)
    };
    let point = Point {
        at: add(a, mul(normal, r - (r + s - far) / 2.0)),
        deep: r + s - far,
        ..Point::default()
    };
    Some((normal, vec![point]))
}

fn box_ball(on: &Body, half: V, ball: V, r: f32) -> Contact {
    let at = turn(sub(ball, on.at), -on.angle);
    let edge = (at.0.clamp(-half.0, half.0), at.1.clamp(-half.1, half.1));
    let d = sub(at, edge);
    let far = d.0.hypot(d.1);
    let (normal, deep) = if far > 1e-4 {
        (mul(d, 1.0 / far), r - far)
    } else {
        // Its middle is inside: out by the nearest side.
        let (x, y) = (half.0 - at.0.abs(), half.1 - at.1.abs());
        if x < y {
            ((at.0.signum(), 0.0), r + x)
        } else {
            ((0.0, at.1.signum()), r + y)
        }
    };
    (deep > 0.0).then(|| {
        let point = Point {
            at: add(on.at, turn(edge, on.angle)),
            deep,
            ..Point::default()
        };
        (turn(normal, on.angle), vec![point])
    })
}

/// Whether an angle seen from the ring's middle is in its gap.
pub fn in_gap(ring: &Body, at: V) -> bool {
    let Shape::Ring(_, middle, wide) = ring.shape else {
        return false;
    };
    let d = sub(at, ring.at);
    let a = d.1.atan2(d.0) - ring.angle - middle;
    ((a + PI).rem_euclid(TAU) - PI).abs() < wide / 2.0
}

fn ring_ball(ring: &Body, ball: V, r: f32) -> Contact {
    let Shape::Ring(radius, middle, wide) = ring.shape else {
        return None;
    };
    if in_gap(ring, ball) {
        // Only the two ends of the ring can be hit.
        let ends = [-wide / 2.0, wide / 2.0].map(|side| {
            let end = turn((radius, 0.0), ring.angle + middle + side);
            add(ring.at, end)
        });
        return ends
            .into_iter()
            .find_map(|end| balls(end, RING_WIDE, ball, r));
    }
    let d = sub(ball, ring.at);
    let far = d.0.hypot(d.1).max(1e-4);
    let deep = r + RING_WIDE - (far - radius).abs();
    let out = mul(d, 1.0 / far);
    let side = if far < radius { -1.0 } else { 1.0 };
    (deep > 0.0).then(|| {
        let point = Point {
            at: add(ring.at, mul(out, radius)),
            deep,
            ..Point::default()
        };
        (mul(out, side), vec![point])
    })
}

/// The side of `a` that `b` is least deep in: how deep, its normal and number.
fn least(a: &Body, half: V, b: &[V; 4]) -> Option<(f32, V, u8)> {
    let mut best: Option<(f32, V, u8)> = None;
    let sides = [
        ((1.0, 0.0), half.0),
        ((0.0, 1.0), half.1),
        ((-1.0, 0.0), half.0),
        ((0.0, -1.0), half.1),
    ];
    for (i, (side, out)) in sides.into_iter().enumerate() {
        let normal = turn(side, a.angle);
        let near = b.iter().map(|p| dot(sub(*p, a.at), normal));
        let deep = out - near.fold(f32::MAX, f32::min);
        if deep <= 0.0 {
            return None;
        }
        if best.is_none_or(|b| deep < b.0 - 1e-3) {
            best = Some((deep, normal, i as u8));
        }
    }
    best
}

fn boxes(a: &Body, b: &Body) -> Contact {
    let (Shape::Box(aw, ah), Shape::Box(bw, bh)) = (a.shape, b.shape) else {
        return None;
    };
    let (ca, cb) = (a.corners(aw, ah), b.corners(bw, bh));
    let on_a = least(a, (aw, ah), &cb)?;
    let on_b = least(b, (bw, bh), &ca)?;
    // The first keeps the face unless the other is clearly better.
    let by_a = on_a.0 <= on_b.0 + 0.005;
    let (face, half, other, normal, side) = if by_a {
        (a, (aw, ah), cb, on_a.1, on_a.2)
    } else {
        (b, (bw, bh), ca, on_b.1, on_b.2)
    };
    // The edge of the other that faces it most.
    let facing = (0..4).min_by(|i, j| {
        let toward = |i: usize| {
            let edge = sub(other[(i + 1) % 4], other[i]);
            dot((edge.1, -edge.0), normal) / edge.0.hypot(edge.1).max(1e-6)
        };
        toward(*i).total_cmp(&toward(*j))
    })?;
    let along = (-normal.1, normal.0);
    let (out, wide) = if side.is_multiple_of(2) {
        half
    } else {
        (half.1, half.0)
    };
    let mut ends = [other[facing], other[(facing + 1) % 4]];
    for way in [1.0, -1.0] {
        let past = ends.map(|p| dot(sub(p, face.at), along) * way - wide);
        if past[0] > 0.0 && past[1] > 0.0 {
            return None;
        }
        for i in 0..2 {
            if past[i] > 0.0 {
                let t = past[i] / (past[i] - past[1 - i]);
                ends[i] = add(ends[i], mul(sub(ends[1 - i], ends[i]), t));
            }
        }
    }
    let name = (u8::from(by_a) << 5) | (side << 3) | ((facing as u8) << 1);
    let points: Vec<Point> = ends
        .into_iter()
        .enumerate()
        .filter_map(|(i, at)| {
            let deep = out - dot(sub(at, face.at), normal);
            (deep > 0.0).then_some(Point {
                at,
                deep,
                name: name | i as u8,
                ..Point::default()
            })
        })
        .collect();
    let normal = if by_a { normal } else { mul(normal, -1.0) };
    (!points.is_empty()).then_some((normal, points))
}

#[cfg(test)]
mod tests {
    use super::*;

    const DT: f32 = 1.0 / 60.0;

    fn ground() -> Physics {
        let mut p = Physics::new(9.8);
        p.put(Body::new(Shape::Box(100.0, 1.0), (0.0, -1.0), 0.0));
        p
    }
    fn run(p: &mut Physics, seconds: f32) {
        for _ in 0..(seconds / DT) as usize {
            p.step(DT, 1.2, &mut Vec::new());
        }
    }

    #[test]
    fn a_stack_stands() {
        let mut p = ground();
        let ids: Vec<_> = (0..6)
            .map(|i| {
                let y = 1.02 + 2.02 * i as f32;
                p.put(Body::new(Shape::Box(1.0, 1.0), (0.0, y), 1.0))
            })
            .collect();
        run(&mut p, 10.0);
        for (i, id) in ids.into_iter().enumerate() {
            let body = p.get(id).expect("it stays");
            assert!((body.at.1 - 1.0 - 2.0 * i as f32).abs() < 0.12, "{body:?}");
            assert!(body.at.0.abs() < 0.05 && body.quick() < 0.05);
        }
    }

    #[test]
    fn a_ball_bounces_as_much_as_it_should() {
        let mut p = ground();
        let mut ball = Body::new(Shape::Ball(1.0), (0.0, 6.0), 1.0);
        ball.bounce = 0.5;
        let id = p.put(ball);
        let mut down = 0f32;
        let mut up = 0f32;
        for _ in 0..90 {
            p.step(DT, 1.2, &mut Vec::new());
            let v = p.get(id).expect("it stays").speed.1;
            down = down.min(v);
            up = up.max(v);
        }
        assert!((up / -down - 0.5).abs() < 0.05, "{down} {up}");
    }

    #[test]
    fn hits_are_told_and_resting_is_not() {
        let mut p = ground();
        p.put(Body::new(Shape::Box(1.0, 1.0), (0.0, 1.0), 1.0));
        let mut hits = Vec::new();
        for _ in 0..60 {
            p.step(DT, 1.2, &mut hits);
        }
        assert!(hits.is_empty());
        p.put(Body::new(Shape::Ball(1.0), (0.0, 8.0), 3.0));
        for _ in 0..90 {
            p.step(DT, 1.2, &mut hits);
        }
        assert!(hits.iter().any(|h| h.force > 40.0), "{hits:?}");
    }

    #[test]
    fn a_ring_keeps_a_ball_out_but_for_its_gap() {
        for (angle, through) in [(0.0, false), (PI, true)] {
            let mut p = Physics::new(0.0);
            p.put(Body::new(Shape::Ring(8.0, angle, 1.5), (0.0, 0.0), 0.0));
            let mut ball = Body::new(Shape::Ball(0.3), (-14.0, 0.0), 3.0);
            ball.speed = (45.0, 0.0);
            ball.thrown = true;
            let id = p.put(ball);
            run(&mut p, 0.25);
            let inside = p.get(id).expect("it stays").at.0 > -7.5;
            assert_eq!(inside, through);
        }
    }
}
