//! Finds a face in a picture and reads what tells it from others: `YuNet` and
//! `SFace`, two small networks of `OpenCV`'s, on the phone's processor.

use std::path::Path;

use rten::Model;
use rten_tensor::prelude::*;
use rten_tensor::NdTensor;

use crate::Fault;

/// A picture, three bytes a pixel: red, green, blue.
pub struct Picture {
    pub width: usize,
    pub height: usize,
    pub rgb: Vec<u8>,
}

impl Picture {
    fn at(&self, x: usize, y: usize) -> [f32; 3] {
        let i = (y * self.width + x) * 3;
        [0, 1, 2].map(|c| self.rgb.get(i + c).copied().map_or(0.0, f32::from))
    }

    /// How light it is in the middle, 0..255.
    pub fn light(&self) -> f32 {
        let (x0, y0) = (self.width / 4, self.height / 4);
        let (mut sum, mut count) = (0.0, 0.0);
        for y in (y0..self.height - y0).step_by(8) {
            for x in (x0..self.width - x0).step_by(8) {
                sum += self.at(x, y).iter().sum::<f32>() / 3.0;
                count += 1.0;
            }
        }
        if count > 0.0 {
            sum / count
        } else {
            0.0
        }
    }
}

type Point = (f32, f32);

/// Where a face is in its picture.
pub struct Face {
    pub width: f32,
    /// The eyes, the nose and the corners of the mouth.
    marks: [Point; 5],
}

impl Face {
    /// A face that is turned so far, for tests.
    #[cfg(test)]
    pub fn looking(width: f32, turned: f32) -> Self {
        let marks = [
            (0.0, 0.0),
            (10.0, 0.0),
            (5.0 + turned * 10.0, 5.0),
            (1.0, 9.0),
            (9.0, 9.0),
        ];
        Self { width, marks }
    }

    /// How far it is turned to a side: 0 straight at the camera, about 0.5
    /// from the side.
    pub fn turned(&self) -> f32 {
        let [a, b, nose, ..] = self.marks;
        let eyes = (b.0 - a.0).hypot(b.1 - a.1).max(1.0);
        (nose.0 - f32::midpoint(a.0, b.0)) / eyes
    }
}

/// What tells a face from others, of length 1.
pub type Reading = Vec<f32>;

/// How alike two faces are, up to 1. Of the same person, mostly over 0.5; of
/// two people, seldom over 0.3.
pub fn alike(a: &[f32], b: &[f32]) -> f32 {
    a.iter().zip(b).map(|(a, b)| a * b).sum()
}

/// The side of the picture that `YuNet` takes.
const FIELD: usize = 640;
/// How sure it must be of a face.
const SURE: f32 = 0.8;
/// The side of the picture that `SFace` takes, and where the marks go in it.
const CROP: usize = 112;
const PLACES: [Point; 5] = [
    (38.2946, 51.6963),
    (73.5318, 51.5014),
    (56.0252, 71.7366),
    (41.5493, 92.3655),
    (70.7299, 92.2041),
];

pub struct Eyes {
    finder: Model,
    reader: Model,
}

impl Eyes {
    pub fn open(finder: &Path, reader: &Path) -> Result<Self, Fault> {
        Ok(Self {
            finder: Model::load_file(finder)?,
            reader: Model::load_file(reader)?,
        })
    }

    /// The largest face in a picture, which is the nearest.
    pub fn find(&self, picture: &Picture) -> Result<Option<Face>, Fault> {
        // As it is, at the field's top left; a larger one made smaller.
        let longest = picture.width.max(picture.height).max(1);
        let scale = (longest as f32 / FIELD as f32).max(1.0);
        let mut field = NdTensor::<f32, 4>::zeros([1, 3, FIELD, FIELD]);
        for y in 0..FIELD.min((picture.height as f32 / scale) as usize) {
            for x in 0..FIELD.min((picture.width as f32 / scale) as usize) {
                let pixel = picture.at((x as f32 * scale) as usize, (y as f32 * scale) as usize);
                for (c, value) in pixel.iter().rev().enumerate() {
                    field[[0, c, y, x]] = *value;
                }
            }
        }
        let out = run(&self.finder, field)?;
        // Class, object, box and marks, each at three sizes of cell.
        let mut best: Option<Face> = None;
        for (size, cell) in [8, 16, 32].into_iter().enumerate() {
            let [Some(class), Some(object), Some(boxes), Some(marks)] =
                [0, 3, 6, 9].map(|kind| out.get(kind + size))
            else {
                return Err("the face finder is another than expected".into());
            };
            let across = FIELD / cell;
            for (i, (class, object)) in class.iter().zip(object).enumerate() {
                let sure = (class.clamp(0.0, 1.0) * object.clamp(0.0, 1.0)).sqrt();
                let (Some(place), Some(marks)) =
                    (boxes.get(i * 4..i * 4 + 4), marks.get(i * 10..i * 10 + 10))
                else {
                    continue;
                };
                let width = place[2].exp() * cell as f32 * scale;
                if sure < SURE || best.as_ref().is_some_and(|b| b.width >= width) {
                    continue;
                }
                let (column, row) = ((i % across) as f32, (i / across) as f32);
                let to = |x: f32, y: f32| {
                    let cell = cell as f32 * scale;
                    ((x + column) * cell, (y + row) * cell)
                };
                best = Some(Face {
                    width,
                    marks: [0, 1, 2, 3, 4].map(|m| to(marks[2 * m], marks[2 * m + 1])),
                });
            }
        }
        Ok(best)
    }

    pub fn read(&self, picture: &Picture, face: &Face) -> Result<Reading, Fault> {
        let out = run(&self.reader, straighten(picture, &face.marks))?;
        let mut reading = out.into_iter().next().unwrap_or_default();
        let length = alike(&reading, &reading).sqrt();
        if length <= 0.0 || !length.is_finite() {
            return Err("the face reader gives nothing".into());
        }
        for value in &mut reading {
            *value /= length;
        }
        Ok(reading)
    }
}

fn run(model: &Model, picture: NdTensor<f32, 4>) -> Result<Vec<Vec<f32>>, Fault> {
    let input = *model.input_ids().first().ok_or("a model without input")?;
    let out = model.run(vec![(input, picture.into())], model.output_ids(), None)?;
    out.into_iter()
        .map(|value| {
            let tensor: rten_tensor::Tensor<f32> = value.try_into()?;
            Ok(tensor.to_vec())
        })
        .collect()
}

/// The face alone, upright and always as large, so that its marks are where
/// the reader expects them.
fn straighten(picture: &Picture, marks: &[Point; 5]) -> NdTensor<f32, 4> {
    let (turn, slant, dx, dy) = fit(&PLACES, marks);
    let mut crop = NdTensor::<f32, 4>::zeros([1, 3, CROP, CROP]);
    for y in 0..CROP {
        for x in 0..CROP {
            let (to_x, to_y) = (x as f32, y as f32);
            let from_x = turn * to_x - slant * to_y + dx;
            let from_y = slant * to_x + turn * to_y + dy;
            let pixel = between(picture, from_x, from_y);
            for (c, value) in pixel.into_iter().enumerate() {
                crop[[0, c, y, x]] = value;
            }
        }
    }
    crop
}

/// What is between the four pixels around a point, black outside.
fn between(picture: &Picture, x: f32, y: f32) -> [f32; 3] {
    if x < 0.0 || y < 0.0 {
        return [0.0; 3];
    }
    let (left, top) = (x as usize, y as usize);
    if left + 1 >= picture.width || top + 1 >= picture.height {
        return [0.0; 3];
    }
    let (right, down) = (x.fract(), y.fract());
    let mix = |a: [f32; 3], b: [f32; 3], part: f32| {
        [0, 1, 2].map(|c| a[c] * (1.0 - part) + b[c] * part)
    };
    let row = |y| mix(picture.at(left, y), picture.at(left + 1, y), right);
    mix(row(top), row(top + 1), down)
}

/// The turn, size and shift that bring `from` closest to `to`:
/// x' = a x - b y + c, y' = b x + a y + d.
fn fit(from: &[Point; 5], to: &[Point; 5]) -> (f32, f32, f32, f32) {
    let middle = |points: &[Point; 5]| {
        let (x, y) = points
            .iter()
            .fold((0.0, 0.0), |sum, p| (sum.0 + p.0, sum.1 + p.1));
        (x / 5.0, y / 5.0)
    };
    let (f, t) = (middle(from), middle(to));
    let (mut along, mut across, mut size) = (0.0, 0.0, 0.0);
    for (a, b) in from.iter().zip(to) {
        let (ax, ay, bx, by) = (a.0 - f.0, a.1 - f.1, b.0 - t.0, b.1 - t.1);
        along += ax * bx + ay * by;
        across += ax * by - ay * bx;
        size += ax * ax + ay * ay;
    }
    let (a, b) = (along / size, across / size);
    (a, b, t.0 - a * f.0 + b * f.1, t.1 - b * f.0 - a * f.1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_turned_face_is_straightened() {
        // A quarter turn, twice as large, and moved.
        let marks = PLACES.map(|(x, y)| (-2.0 * y + 300.0, 2.0 * x + 40.0));
        let (a, b, dx, dy) = fit(&PLACES, &marks);
        assert!(a.abs() < 1e-3 && (b - 2.0).abs() < 1e-3);
        assert!((dx - 300.0).abs() < 1e-2 && (dy - 40.0).abs() < 1e-2);
    }

    #[test]
    fn a_face_from_the_side_is_told() {
        let face = |marks| Face { width: 1.0, marks };
        assert!(face(PLACES).turned().abs() < 0.05);
        let mut marks = PLACES;
        marks[2].0 += 15.0;
        assert!(face(marks).turned() > 0.3);
    }

    #[test]
    fn a_point_between_pixels_is_mixed_and_outside_is_black() {
        let picture = Picture {
            width: 2,
            height: 2,
            rgb: vec![0, 0, 0, 100, 100, 100, 0, 0, 0, 100, 100, 100],
        };
        assert!((between(&picture, 0.25, 0.5)[0] - 25.0).abs() < 1e-3);
        assert!(between(&picture, -1.0, 0.0)[0].abs() < 1e-6);
        assert!(between(&picture, 1.0, 0.0)[0].abs() < 1e-6);
    }
}
