//! Pages sent as pictures, PWG Raster and Apple's URF, made into a PDF of
//! the size they were printed at. Both pack a line alike: how often it
//! repeats, then runs of one pixel or of several.

use std::io::{self, BufRead, Read, Seek, Write};

use flate2::write::ZlibEncoder;
use flate2::Compression;

pub const PWG: &[u8] = b"RaS2";
pub const URF: &[u8] = b"UNIRAST\0";
/// Dots to a side, over which a page is refused.
const MOST: usize = 20_000;
/// Pages, over which a job is.
const PAGES: usize = 2000;

fn bad(what: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, what.to_owned())
}

struct Page {
    width: usize,
    height: usize,
    dpi: usize,
    /// Bytes to a pixel: 1 for grey, 3 for colour.
    depth: usize,
}

impl Page {
    fn read(input: &mut impl BufRead, apple: bool) -> io::Result<Option<Self>> {
        if input.fill_buf()?.is_empty() {
            return Ok(None);
        }
        let mut head = [0; 1796];
        let head = if apple {
            &mut head[..32]
        } else {
            &mut head[..]
        };
        input.read_exact(head)?;
        let number = |at: usize| {
            let bytes = [head[at], head[at + 1], head[at + 2], head[at + 3]];
            usize::try_from(u32::from_be_bytes(bytes)).unwrap_or(usize::MAX)
        };
        let (width, height, dpi, bits, plain) = if apple {
            (
                number(12),
                number(16),
                number(20),
                usize::from(head[0]),
                true,
            )
        } else {
            (
                number(372),
                number(376),
                number(276),
                number(388),
                number(384) == 8,
            )
        };
        if !(1..=MOST).contains(&width) || !(1..=MOST).contains(&height) {
            return Err(bad("a page of no size a page has"));
        }
        if !plain || !matches!(bits, 8 | 24) {
            return Err(bad("colours this printer does not say it takes"));
        }
        Ok(Some(Self {
            width,
            height,
            dpi: dpi.clamp(72, 1200),
            depth: bits / 8,
        }))
    }

    fn line(&self, input: &mut impl Read, line: &mut [u8]) -> io::Result<()> {
        let mut at = 0;
        while at < line.len() {
            let mut count = [0];
            input.read_exact(&mut count)?;
            match count[0] {
                128 => {
                    line[at..].fill(255);
                    at = line.len();
                }
                n @ 0..128 => {
                    let mut pixel = [0; 3];
                    let pixel = &mut pixel[..self.depth];
                    input.read_exact(pixel)?;
                    let end = (at + (usize::from(n) + 1) * self.depth).min(line.len());
                    for spot in line[at..end].chunks_mut(self.depth) {
                        spot.copy_from_slice(&pixel[..spot.len()]);
                    }
                    at = end;
                }
                n => {
                    let end = (at + (257 - usize::from(n)) * self.depth).min(line.len());
                    input.read_exact(&mut line[at..end])?;
                    at = end;
                }
            }
        }
        Ok(())
    }
}

/// Writes the pages of `input` to `out` as a PDF.
pub fn to_pdf(input: &mut impl BufRead, out: &mut (impl Write + Seek)) -> io::Result<()> {
    let mut sync = [0; 4];
    input.read_exact(&mut sync)?;
    let apple = sync == URF[..4];
    if apple {
        // The rest of its name and how many pages it says it has.
        input.read_exact(&mut [0; 8])?;
    } else if sync != PWG {
        return Err(bad("not a page in pictures"));
    }
    let start = out.stream_position()?;
    // Objects 1 and 2 are the book and its list of pages; each page is three.
    let mut places = vec![0; 2];
    let mut pages = 0;
    out.write_all(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")?;
    while let Some(page) = Page::read(input, apple)? {
        pages += 1;
        if pages > PAGES {
            return Err(bad("too many pages"));
        }
        let first = 3 * pages;
        places.push(out.stream_position()? - start);
        let points = |dots: usize| {
            format!(
                "{:.2}",
                f64::from(u32::try_from(dots * 72).unwrap_or(0))
                    / f64::from(u32::try_from(page.dpi).unwrap_or(1))
            )
        };
        let (wide, high) = (points(page.width), points(page.height));
        write!(
            out,
            "{first} 0 obj\n<</Type/Page/Parent 2 0 R/MediaBox[0 0 {wide} {high}]/Contents {} 0 R/Resources<</XObject<</P {} 0 R>>>>>>\nendobj\n",
            first + 1,
            first + 2
        )?;
        places.push(out.stream_position()? - start);
        let draw = format!("{wide} 0 0 {high} 0 0 cm /P Do");
        write!(
            out,
            "{} 0 obj\n<</Length {}>>\nstream\n{draw}\nendstream\nendobj\n",
            first + 1,
            draw.len()
        )?;
        places.push(out.stream_position()? - start);
        // Its length is known once it is packed: written over the gap then.
        write!(
            out,
            "{} 0 obj\n<</Type/XObject/Subtype/Image/Width {}/Height {}/BitsPerComponent 8/ColorSpace/{}/Filter/FlateDecode/Length ",
            first + 2,
            page.width,
            page.height,
            if page.depth == 1 { "DeviceGray" } else { "DeviceRGB" }
        )?;
        let gap = out.stream_position()?;
        write!(out, "{:<12}>>\nstream\n", "")?;
        let from = out.stream_position()?;
        let mut packed = ZlibEncoder::new(&mut *out, Compression::fast());
        let mut line = vec![0; page.width * page.depth];
        let mut left = page.height;
        while left > 0 {
            let mut repeat = [0];
            input.read_exact(&mut repeat)?;
            page.line(input, &mut line)?;
            let times = left.min(usize::from(repeat[0]) + 1);
            for _ in 0..times {
                packed.write_all(&line)?;
            }
            left -= times;
        }
        packed.finish()?;
        let end = out.stream_position()?;
        out.seek(io::SeekFrom::Start(gap))?;
        write!(out, "{}", end - from)?;
        out.seek(io::SeekFrom::Start(end))?;
        out.write_all(b"\nendstream\nendobj\n")?;
    }
    if pages == 0 {
        return Err(bad("no pages"));
    }
    places[0] = out.stream_position()? - start;
    out.write_all(b"1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n")?;
    places[1] = out.stream_position()? - start;
    let kids: String = (1..=pages).map(|p| format!("{} 0 R ", 3 * p)).collect();
    write!(
        out,
        "2 0 obj\n<</Type/Pages/Count {pages}/Kids[{kids}]>>\nendobj\n"
    )?;
    let table = out.stream_position()? - start;
    write!(out, "xref\n0 {}\n0000000000 65535 f \n", places.len() + 1)?;
    for place in &places {
        write!(out, "{place:010} 00000 n \n")?;
    }
    write!(
        out,
        "trailer\n<</Size {}/Root 1 0 R>>\nstartxref\n{table}\n%%EOF\n",
        places.len() + 1
    )?;
    out.flush()
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
pub mod tests {
    use super::*;
    use hayro::hayro_interpret::InterpreterSettings;
    use hayro::hayro_syntax::Pdf;
    use hayro::{PixmapSettings, RenderCache, RenderSettings};
    use std::io::Cursor;

    pub fn pwg(width: u32, height: u32, bits: u32, lines: &[u8]) -> Vec<u8> {
        let mut head = vec![0; 1796];
        for (at, n) in [
            (276, 72),
            (372, width),
            (376, height),
            (384, 8),
            (388, bits),
        ] {
            head[at..at + 4].copy_from_slice(&n.to_be_bytes());
        }
        [PWG, &head, lines].concat()
    }

    fn pdf(sent: &[u8]) -> io::Result<Vec<u8>> {
        let mut out = Cursor::new(Vec::new());
        to_pdf(&mut &sent[..], &mut out)?;
        Ok(out.into_inner())
    }

    /// The page as another program draws it: red, green, blue of each dot.
    fn drawn(pdf: Vec<u8>) -> Vec<[u8; 3]> {
        let pdf = Pdf::new(pdf).unwrap();
        let picture = hayro::render(
            &pdf.pages()[0],
            &RenderCache::new(),
            &InterpreterSettings::default(),
            &RenderSettings::default(),
            &PixmapSettings::default(),
        );
        picture.data().iter().map(|p| [p.r, p.g, p.b]).collect()
    }

    #[test]
    fn grey_lines_repeat_run_and_end_in_white() {
        // Twice: two dots of 0x10, then 0x20 and 0x30. Then black, and white.
        let sent = pwg(4, 3, 8, &[1, 1, 0x10, 255, 0x20, 0x30, 0, 0, 0, 0x80]);
        let grey: Vec<u8> = drawn(pdf(&sent).unwrap()).iter().map(|p| p[0]).collect();
        assert_eq!(
            grey,
            [0x10, 0x10, 0x20, 0x30, 0x10, 0x10, 0x20, 0x30, 0, 255, 255, 255]
        );
    }

    #[test]
    fn apple_pages_have_colour() {
        let mut sent = [URF, &1u32.to_be_bytes()].concat();
        let mut head = [0; 32];
        head[0] = 24;
        for (at, n) in [(12, 2u32), (16, 1), (20, 72)] {
            head[at..at + 4].copy_from_slice(&n.to_be_bytes());
        }
        sent.extend(head);
        sent.extend([0, 1, 0x11, 0x22, 0x33]);
        assert_eq!(drawn(pdf(&sent).unwrap()), [[0x11, 0x22, 0x33]; 2]);
    }

    #[test]
    fn what_is_no_page_is_refused() {
        for sent in [
            b"%PDF-1.7 not pictures".to_vec(),
            PWG.to_vec(),
            pwg(0, 3, 8, &[]),
            pwg(u32::MAX, u32::MAX, 24, &[]),
            pwg(4, 3, 16, &[]),
            pwg(4, 3, 8, &[1, 1]),
        ] {
            assert!(pdf(&sent).is_err());
        }
    }
}
