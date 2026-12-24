//! Folders and files the owner adds to a list, the Reader's books or Media's
//! audiobooks, and the looking around the phone to pick them. The apps see
//! none of the owner's files, so it is done for them.

use std::ffi::OsStr;
use std::fs;
use std::path::{Path, PathBuf};

use serde::Serialize;

use crate::{service, Fault};

pub struct Chosen {
    /// Where they are kept.
    file: &'static str,
    /// The owner's folder and the memory cards': nothing else is shown.
    home: PathBuf,
    cards: PathBuf,
    /// Those the list has anyway.
    usual: Vec<PathBuf>,
    paths: Vec<PathBuf>,
}

#[derive(Serialize)]
struct Row {
    name: String,
    path: String,
    folder: bool,
    /// The owner added it, and can take it off again.
    chosen: bool,
    /// The list has what is in it.
    listed: bool,
}

#[derive(Serialize)]
struct Seen {
    name: String,
    chosen: bool,
    listed: bool,
    /// It can be added: the owner's whole folder cannot.
    whole: bool,
    rows: Vec<Row>,
    /// What was added, told with the places to look in.
    added: Vec<Row>,
}

fn name(path: &Path) -> String {
    path.file_name()
        .unwrap_or_default()
        .to_string_lossy()
        .into_owned()
}

/// Where memory cards and USB drives are mounted.
pub fn cards() -> PathBuf {
    let user = std::env::var("USER").unwrap_or_else(|_| "user".into());
    PathBuf::from("/run/media").join(user)
}

impl Chosen {
    pub fn load(file: &'static str, usual: Vec<PathBuf>) -> Self {
        Self::among(file, marathon_rt::dirs::home(), cards(), usual)
    }

    fn among(file: &'static str, home: PathBuf, cards: PathBuf, usual: Vec<PathBuf>) -> Self {
        Self {
            file,
            home,
            cards,
            usual,
            paths: service::load(file),
        }
    }

    pub fn paths(&self) -> &[PathBuf] {
        &self.paths
    }

    fn listed(&self, path: &Path) -> bool {
        self.usual
            .iter()
            .filter_map(|usual| fs::canonicalize(usual).ok())
            .chain(self.paths.iter().cloned())
            .any(|folder| path.starts_with(folder))
    }

    /// `path` as it really is, when the owner would find it in Files: not a
    /// hidden one, nor one that a link leads out to.
    fn allowed(&self, path: &str) -> Result<PathBuf, Fault> {
        let real = fs::canonicalize(path)?;
        let shown = [&self.home, &self.cards]
            .into_iter()
            .filter_map(|root| fs::canonicalize(root).ok())
            .filter_map(|root| real.strip_prefix(root).ok().map(Path::to_owned))
            .any(|rest| rest.iter().all(|part| !hidden(part)));
        if shown {
            Ok(real)
        } else {
            Err("this is not in your folders".into())
        }
    }

    /// The whole of the owner's folder is no list, nor is that of all cards.
    fn whole(&self, path: &Path) -> bool {
        [&self.home, &self.cards]
            .into_iter()
            .all(|root| fs::canonicalize(root).map_or(true, |root| root != path))
    }

    fn row(&self, path: &Path, folder: bool) -> Row {
        Row {
            name: name(path),
            folder,
            chosen: self.paths.iter().any(|p| p == path),
            listed: self.listed(path),
            path: path.to_string_lossy().into_owned(),
        }
    }

    /// The folders in `path` and its `wanted` files, as JSON; with "" the
    /// places to look in, and what was added.
    pub fn look(&self, path: &str, wanted: fn(&Path) -> bool) -> Result<String, Fault> {
        if path.is_empty() {
            let mut places = vec![self.home.clone()];
            places.extend(entries(&self.cards).into_iter().filter(|p| p.is_dir()));
            return Ok(serde_json::to_string(&Seen {
                name: String::new(),
                chosen: false,
                listed: false,
                whole: false,
                rows: places.iter().map(|p| self.row(p, true)).collect(),
                added: self
                    .paths
                    .iter()
                    // What is gone, or on a card that is out, is a folder too.
                    .map(|p| self.row(p, !p.is_file()))
                    .collect(),
            })?);
        }
        let real = self.allowed(path)?;
        let (folders, files): (Vec<_>, Vec<_>) = entries(&real)
            .into_iter()
            .filter(|p| p.to_str().is_some())
            .partition(|p| p.is_dir());
        let rows = folders
            .iter()
            .map(|p| self.row(p, true))
            .chain(
                files
                    .iter()
                    .filter(|p| wanted(p))
                    .map(|p| self.row(p, false)),
            )
            .collect();
        Ok(serde_json::to_string(&Seen {
            name: name(&real),
            chosen: self.paths.contains(&real),
            listed: self.listed(&real),
            whole: self.whole(&real),
            rows,
            added: Vec::new(),
        })?)
    }

    pub fn add(&mut self, path: &str, wanted: fn(&Path) -> bool) -> Result<(), Fault> {
        let real = self.allowed(path)?;
        if !(real.is_dir() && self.whole(&real) || real.is_file() && wanted(&real)) {
            return Err("this cannot be added".into());
        }
        if self.listed(&real) {
            return Ok(());
        }
        // Those in it come with it.
        self.paths.retain(|p| !p.starts_with(&real));
        self.paths.push(real);
        self.paths.sort();
        service::save(self.file, &self.paths)
    }

    /// The files themselves stay where they are.
    pub fn remove(&mut self, path: &str) -> Result<(), Fault> {
        self.paths.retain(|p| p != Path::new(path));
        service::save(self.file, &self.paths)
    }
}

fn hidden(part: &OsStr) -> bool {
    part.to_string_lossy().starts_with('.')
}

/// What Files would show in `folder`, by name; links are left out.
fn entries(folder: &Path) -> Vec<PathBuf> {
    let mut found: Vec<PathBuf> = fs::read_dir(folder)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| !hidden(&e.file_name()))
        .filter(|e| e.file_type().is_ok_and(|kind| !kind.is_symlink()))
        .map(|e| e.path())
        .collect();
    found.sort_by_cached_key(|p| crate::reader::book::natural(&name(p)));
    found
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    fn is_text(path: &Path) -> bool {
        path.extension().is_some_and(|e| e == "txt")
    }

    #[test]
    fn folders_are_looked_into_and_added() {
        let _one = service::tests::data();
        let dir = tempfile::tempdir().unwrap();
        let home = fs::canonicalize(dir.path()).unwrap().join("home");
        for folder in ["Books", "Old/deep", ".secret"] {
            fs::create_dir_all(home.join(folder)).unwrap();
        }
        for file in ["Old/b.txt", "Old/a.png", ".secret/k.txt", "../out.txt"] {
            fs::write(home.join(file), "x").unwrap();
        }
        std::env::set_var("XDG_DATA_HOME", dir.path().join("data"));
        std::os::unix::fs::symlink(home.join("../out.txt"), home.join("Old/link.txt")).unwrap();
        let load = || {
            Chosen::among(
                "chosen-test.json",
                home.clone(),
                dir.path().join("none"),
                vec![home.join("Books")],
            )
        };
        let mut chosen = load();
        let at = |path: &str| home.join(path).to_string_lossy().into_owned();
        let see = |chosen: &Chosen, path: &str| -> serde_json::Value {
            serde_json::from_str(&chosen.look(path, is_text).unwrap()).unwrap()
        };

        let top = see(&chosen, "");
        assert_eq!(top["rows"][0]["path"], at("").trim_end_matches('/'));
        let inside = see(&chosen, &at(""));
        assert_eq!(inside["whole"], false);
        assert_eq!(inside["rows"].as_array().unwrap().len(), 2);
        assert_eq!(inside["rows"][0]["listed"], true);
        let old = see(&chosen, &at("Old"));
        let names: Vec<_> = old["rows"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r["name"].as_str().unwrap())
            .collect();
        assert_eq!(names, ["deep", "b.txt"]);

        for wrong in [
            "",
            ".secret",
            ".secret/k.txt",
            "Old/link.txt",
            "Old/a.png",
            "gone",
        ] {
            assert!(chosen.add(&at(wrong), is_text).is_err(), "{wrong}");
        }
        chosen.add(&at("Books"), is_text).unwrap();
        assert_eq!(chosen.paths(), [] as [PathBuf; 0]);
        chosen.add(&at("Old/b.txt"), is_text).unwrap();
        assert_eq!(see(&chosen, &at("Old"))["rows"][1]["chosen"], true);
        chosen.add(&at("Old"), is_text).unwrap();
        assert_eq!(load().paths(), [home.join("Old")]);
        assert_eq!(see(&chosen, "")["added"][0]["name"], "Old");
        chosen.remove(&at("Old")).unwrap();
        assert_eq!(load().paths(), [] as [PathBuf; 0]);
    }
}
