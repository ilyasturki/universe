//! An extension's archive or folder read entry by entry, by what its bytes hold and never by what they announce.

use std::collections::{BTreeMap, BTreeSet};
use std::io::Read;
use std::os::unix::fs::PermissionsExt;
use std::path::{Component, Path, PathBuf};

use crate::components::Format;
use crate::{Error, Result};

#[derive(Clone, Copy)]
pub struct Caps {
    pub bytes: u64,
    pub files: usize,
}

/// The registry's own.
pub const CAPS: Caps = Caps { bytes: 500_000_000, files: 20_000 };
const MAX_MANIFEST: u64 = 1_000_000;
/// Folders in folders: each one past it costs a frame of every walk, and a path the system may refuse.
const MAX_DEPTH: usize = 32;
/// What a tar adds around its files: headers, padding, long names.
const TAR_OVERHEAD: u64 = 32_000_000;
const XZ_MEMORY: u64 = 256_000_000;

enum What {
    Dir,
    File { executable: bool },
    Link(PathBuf),
    Hard(PathBuf),
}

fn bad(why: String) -> Error {
    Error::Invalid(why)
}

fn shown(path: &Path) -> String {
    crate::plain::line(&path.to_string_lossy(), 120)
}

fn too_deep() -> Error {
    bad(format!("it holds folders over {MAX_DEPTH} deep"))
}

/// `path` without its `.`, refused when it leaves the folder it is read from.
fn inside(path: &Path) -> Result<PathBuf> {
    let mut out = PathBuf::new();
    for part in path.components() {
        match part {
            Component::Normal(p) => out.push(p),
            Component::CurDir => {}
            _ => return Err(bad(format!("the archive holds a path leading outside it: {}", shown(path)))),
        }
    }
    if out.iter().count() > MAX_DEPTH {
        return Err(too_deep());
    }
    Ok(out)
}

struct Counted<R> {
    inner: R,
    left: u64,
    over: String,
}

impl<R: Read> Read for Counted<R> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let n = self.inner.read(buf)?;
        self.left = self.left.checked_sub(n as u64).ok_or_else(|| std::io::Error::other(self.over.clone()))?;
        Ok(n)
    }
}

fn too_big(caps: Caps) -> String {
    format!("it unpacks to over {} MB", caps.bytes / 1_000_000)
}

type Visit<'a> = dyn FnMut(&Path, What, &mut dyn Read) -> Result<()> + 'a;

/// Every entry of the archive, in order, refused past `caps`; a file's bytes are read whole whether `visit` takes them or not.
fn walk(file: &Path, format: Format, caps: Caps, visit: &mut Visit) -> Result<()> {
    let mut seen = BTreeSet::new();
    let mut left = caps.bytes;
    let mut each = |path: PathBuf, what: What, data: &mut dyn Read| -> Result<()> {
        if path.as_os_str().is_empty() {
            return Ok(());
        }
        if !seen.insert(path.clone()) && !matches!(what, What::Dir) {
            return Err(bad(format!("the archive holds {} twice", shown(&path))));
        }
        if seen.len() > caps.files {
            return Err(bad(format!("it holds over {} files", caps.files)));
        }
        let mut counted = Counted { inner: data, left, over: too_big(caps) };
        visit(&path, what, &mut counted)?;
        std::io::copy(&mut counted, &mut std::io::sink()).map_err(|e| bad(e.to_string()))?;
        left = counted.left;
        Ok(())
    };
    let source = std::fs::File::open(file)?;
    if format == Format::Zip {
        let broken = |e: zip::result::ZipError| bad(format!("the zip does not read: {}", crate::plain::line(&e.to_string(), 200)));
        let mut archive = zip::ZipArchive::new(std::io::BufReader::new(source)).map_err(broken)?;
        if archive.len() > caps.files {
            return Err(bad(format!("it holds over {} files", caps.files)));
        }
        for n in 0..archive.len() {
            let mut entry = archive.by_index(n).map_err(broken)?;
            let path = inside(Path::new(&*entry.name().map_err(broken)?))?;
            let mode = entry.unix_mode().unwrap_or(0o644);
            let what = if entry.is_dir() {
                What::Dir
            } else {
                match mode & 0o170_000 {
                    0 | 0o100_000 => What::File { executable: mode & 0o111 != 0 },
                    0o120_000 => {
                        let mut target = String::new();
                        (&mut entry).take(4096).read_to_string(&mut target)?;
                        What::Link(target.into())
                    }
                    _ => return Err(bad(format!("{} is no file, folder or link", shown(&path)))),
                }
            };
            each(path, what, &mut entry)?;
        }
        return Ok(());
    }
    let source = std::io::BufReader::new(source);
    let reader: Box<dyn Read> = match format {
        Format::TarGz => Box::new(flate2::bufread::MultiGzDecoder::new(source)),
        Format::TarXz => {
            const CONCATENATED: u32 = 0x08;
            let stream = liblzma::stream::Stream::new_stream_decoder(XZ_MEMORY, CONCATENATED).map_err(|e| bad(e.to_string()))?;
            Box::new(liblzma::bufread::XzDecoder::new_stream(source, stream))
        }
        _ => Box::new(source),
    };
    let mut archive = tar::Archive::new(Counted { inner: reader, left: caps.bytes + TAR_OVERHEAD, over: too_big(caps) });
    let broken = |e: std::io::Error| bad(format!("the tar does not read: {}", crate::plain::line(&e.to_string(), 200)));
    for entry in archive.entries().map_err(broken)? {
        let mut entry = entry.map_err(broken)?;
        let path = inside(&entry.path().map_err(broken)?)?;
        let target = |e: &tar::Entry<_>| -> Result<PathBuf> { Ok(e.link_name().map_err(broken)?.unwrap_or_default().into_owned()) };
        let what = match entry.header().entry_type() {
            tar::EntryType::Regular | tar::EntryType::Continuous => What::File { executable: entry.header().mode().map_err(broken)? & 0o111 != 0 },
            tar::EntryType::Directory => What::Dir,
            tar::EntryType::Symlink => What::Link(target(&entry)?),
            tar::EntryType::Link => What::Hard(inside(&target(&entry)?)?),
            tar::EntryType::XGlobalHeader => continue,
            _ => return Err(bad(format!("{} is no file, folder or link", shown(&path)))),
        };
        each(path, what, &mut entry)?;
    }
    Ok(())
}

/// What an extension says of itself, read without writing a file.
#[derive(PartialEq)]
pub struct Peeked {
    /// Where its manifest sits, empty at the root.
    pub root: PathBuf,
    pub kind: &'static str,
    pub manifest: String,
    paths: BTreeSet<PathBuf>,
}

impl Peeked {
    pub fn holds(&self, rel: &str) -> bool {
        self.paths.contains(&self.root.join(rel))
    }

    fn new(paths: BTreeSet<PathBuf>, manifests: BTreeMap<PathBuf, String>) -> Result<Peeked> {
        let kinds = |root: &Path| {
            let file = |k: &&'static str| manifests.contains_key(&root.join(format!("{k}.toml")));
            crate::extensions::KINDS.into_iter().filter(file).collect::<Vec<_>>()
        };
        let tops: BTreeSet<&Path> = paths.iter().filter_map(|p| p.iter().next().map(Path::new)).collect();
        let root = match tops.first() {
            Some(only) if kinds(Path::new("")).is_empty() && tops.len() == 1 => only.to_path_buf(),
            _ => PathBuf::new(),
        };
        let kind = match kinds(&root).as_slice() {
            [kind] => *kind,
            [] => return Err(bad("no module.toml, source.toml or theme.toml at its root: it is no extension".into())),
            _ => return Err(bad("more than one of module.toml, source.toml and theme.toml: an extension is of one kind".into())),
        };
        let manifest = manifests[&root.join(format!("{kind}.toml"))].clone();
        Ok(Peeked { root, kind, manifest, paths })
    }
}

fn is_manifest(path: &Path) -> bool {
    path.iter().count() <= 2
        && path.extension().is_some_and(|e| e == "toml")
        && path.file_stem().is_some_and(|s| crate::extensions::KINDS.iter().any(|k| s == *k))
}

fn text(path: &Path, data: &mut dyn Read) -> Result<String> {
    let mut bytes = Vec::new();
    data.take(MAX_MANIFEST + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > MAX_MANIFEST {
        return Err(bad(format!("{} is over {} MB", shown(path), MAX_MANIFEST / 1_000_000)));
    }
    String::from_utf8(bytes).map_err(|_| bad(format!("{} is no UTF-8 text", shown(path))))
}

pub fn peek(file: &Path, format: Format, caps: Caps) -> Result<Peeked> {
    let (mut paths, mut manifests) = (BTreeSet::new(), BTreeMap::new());
    walk(file, format, caps, &mut |path, what, data| {
        if matches!(what, What::File { .. }) && is_manifest(path) {
            manifests.insert(path.to_path_buf(), text(path, data)?);
        }
        paths.insert(path.to_path_buf());
        Ok(())
    })?;
    Peeked::new(paths, manifests)
}

pub fn peek_folder(dir: &Path, skip: impl Fn(&str) -> bool + Copy, caps: Caps) -> Result<Peeked> {
    let (mut paths, mut manifests) = (BTreeSet::new(), BTreeMap::new());
    for rel in tree(dir, skip, caps)? {
        if is_manifest(&rel) && dir.join(&rel).symlink_metadata()?.is_file() {
            manifests.insert(rel.clone(), text(&rel, &mut std::fs::File::open(dir.join(&rel))?)?);
        }
        paths.insert(rel);
    }
    Peeked::new(paths, manifests)
}

fn write(to: &Path, data: &mut dyn Read, executable: bool) -> Result<()> {
    std::fs::create_dir_all(to.parent().unwrap_or(to))?;
    let mut out = std::fs::OpenOptions::new().write(true).create_new(true).open(to)?;
    std::io::copy(data, &mut out).map_err(|e| bad(format!("{}: {e}", shown(Path::new(to.file_name().unwrap_or_default())))))?;
    out.set_permissions(std::fs::Permissions::from_mode(if executable { 0o755 } else { 0o644 }))?;
    Ok(())
}

/// Into `dir`, which is new. Links come after every file, so that none is written through one, and none leads out of `root`.
pub fn unpack(file: &Path, format: Format, dir: &Path, root: &Path, caps: Caps) -> Result<()> {
    let (mut links, mut files) = (Vec::new(), BTreeSet::new());
    std::fs::create_dir_all(dir)?;
    walk(file, format, caps, &mut |path, what, data| {
        let to = dir.join(path);
        match what {
            What::Dir => std::fs::create_dir_all(&to)?,
            What::File { executable } => {
                write(&to, data, executable)?;
                files.insert(path.to_path_buf());
            }
            What::Hard(target) if files.contains(&target) => {
                std::fs::create_dir_all(to.parent().unwrap_or(&to))?;
                std::fs::hard_link(dir.join(&target), &to)?;
            }
            What::Hard(target) => return Err(bad(format!("{} links to {}, which the archive does not hold before it", shown(path), shown(&target)))),
            What::Link(target) => links.push((to, target)),
        }
        Ok(())
    })?;
    let linked: BTreeSet<&Path> = links.iter().map(|(to, _)| to.as_path()).collect();
    if let Some((to, _)) = links.iter().find(|(to, _)| to.ancestors().skip(1).any(|a| linked.contains(a))) {
        return Err(bad(format!("{} lies under a link", shown(to.strip_prefix(dir).unwrap_or(to)))));
    }
    for (to, target) in links {
        std::fs::create_dir_all(to.parent().unwrap_or(&to))?;
        std::os::unix::fs::symlink(target, to)?;
    }
    tree(&dir.join(root), |_| false, caps).map(drop)
}

/// `from`, its `.git` left out, into `dir`, which is new.
pub fn copy(from: &Path, dir: &Path, caps: Caps) -> Result<()> {
    std::fs::create_dir_all(dir)?;
    let mut left = caps.bytes;
    for rel in tree(from, git, caps)? {
        let (src, to) = (from.join(&rel), dir.join(&rel));
        let meta = src.symlink_metadata()?;
        if meta.is_dir() {
            std::fs::create_dir_all(&to)?;
        } else if meta.is_symlink() {
            std::os::unix::fs::symlink(std::fs::read_link(&src)?, &to)?;
        } else {
            let mut data = Counted { inner: std::fs::File::open(&src)?, left, over: too_big(caps) };
            write(&to, &mut data, meta.permissions().mode() & 0o111 != 0)?;
            left = data.left;
        }
    }
    tree(dir, |_| false, caps).map(drop)
}

pub fn git(name: &str) -> bool {
    name == ".git"
}

/// Every file, folder and link under `root` by its path there, sorted, those `skip` names left out; a link leading out, a pipe
/// or a device is refused.
pub fn tree(root: &Path, skip: impl Fn(&str) -> bool + Copy, caps: Caps) -> Result<Vec<PathBuf>> {
    fn walk(root: &Path, dir: &Path, skip: impl Fn(&str) -> bool + Copy, caps: Caps, left: &mut u64, found: &mut Vec<PathBuf>) -> Result<()> {
        for e in std::fs::read_dir(dir)?.flatten().filter(|e| !skip(&e.file_name().to_string_lossy())) {
            let path = e.path();
            let relative = path.strip_prefix(root).unwrap_or(&path).to_path_buf();
            let kind = e.file_type()?;
            if kind.is_symlink() {
                let target = std::fs::read_link(&path)?;
                // `..` only leads, and never above the root: the link holds wherever the folder is moved.
                let climbs = target.components().take_while(|c| *c == Component::ParentDir).count();
                let stays =
                    climbs < relative.components().count() && target.components().skip(climbs).all(|c| matches!(c, Component::Normal(_) | Component::CurDir));
                if !stays || !std::fs::canonicalize(&path).is_ok_and(|to| to.starts_with(root)) {
                    return Err(bad(format!("{} links outside the folder", shown(&relative))));
                }
            } else if kind.is_file() {
                *left = left.checked_sub(e.metadata()?.len()).ok_or_else(|| bad(too_big(caps)))?;
            } else if !kind.is_dir() {
                return Err(bad(format!("{} is no file, folder or link", shown(&relative))));
            }
            found.push(relative);
            if found.len() > caps.files {
                return Err(bad(format!("it holds over {} files", caps.files)));
            }
            if kind.is_dir() {
                if path.strip_prefix(root).unwrap_or(&path).iter().count() >= MAX_DEPTH {
                    return Err(too_deep());
                }
                walk(root, &path, skip, caps, left, found)?;
            }
        }
        Ok(())
    }
    let root = std::fs::canonicalize(root)?;
    let mut found = Vec::new();
    walk(&root, &root, skip, caps, &mut { caps.bytes }, &mut found)?;
    found.sort();
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SMALL: Caps = Caps { bytes: 100_000, files: 20 };

    fn tar_of(dir: &Path, name: &str, fill: impl Fn(&mut tar::Builder<Vec<u8>>)) -> PathBuf {
        let mut b = tar::Builder::new(Vec::new());
        let mut h = tar::Header::new_ustar();
        h.set_size(6);
        h.set_mode(0o644);
        b.append_data(&mut h, "x/theme.toml", &b"api=2\n"[..]).unwrap();
        fill(&mut b);
        let file = dir.join(name);
        std::fs::write(&file, b.into_inner().unwrap()).unwrap();
        file
    }

    fn entry(b: &mut tar::Builder<Vec<u8>>, kind: tar::EntryType, path: &str, target: &str, data: &[u8]) {
        let mut h = tar::Header::new_ustar();
        h.as_mut_bytes()[..path.len()].copy_from_slice(path.as_bytes());
        h.set_entry_type(kind);
        h.set_mode(0o644);
        h.set_size(data.len() as u64);
        if !target.is_empty() {
            h.set_link_name_literal(target).unwrap();
        }
        h.set_cksum();
        b.append(&h, data).unwrap();
    }

    #[test]
    fn a_hostile_archive_is_refused_and_writes_nothing_outside() {
        use tar::EntryType as T;
        let tmp = tempfile::tempdir().unwrap();
        type Pack = Box<dyn Fn(&mut tar::Builder<Vec<u8>>)>;
        let cases: [(&str, &str, Pack); 14] = [
            (
                "deep",
                "deep",
                Box::new(|b| {
                    let mut h = tar::Header::new_gnu();
                    h.set_size(0);
                    b.append_data(&mut h, "x/".repeat(20_000) + "f", &b""[..]).unwrap();
                }),
            ),
            ("dots", "outside", Box::new(|b| entry(b, T::Regular, "x/../../out", "", b"x"))),
            ("root", "outside", Box::new(|b| entry(b, T::Regular, "/out", "", b"x"))),
            ("link", "outside", Box::new(|b| entry(b, T::Symlink, "x/l", "../../out", b""))),
            (
                "chain",
                "under a link",
                Box::new(|b| {
                    entry(b, T::Symlink, "x/a", "../..", b"");
                    entry(b, T::Symlink, "x/a/out", "anywhere", b"");
                }),
            ),
            ("climbs", "outside", Box::new(|b| entry(b, T::Symlink, "x/l", "../x/theme.toml", b""))),
            ("sibling", "outside", Box::new(|b| entry(b, T::Symlink, "x/l", "..", b""))),
            ("absolute", "outside", Box::new(|b| entry(b, T::Symlink, "x/l", "/etc/hostname", b""))),
            (
                "through",
                "",
                Box::new(|b| {
                    entry(b, T::Symlink, "x/d", "../..", b"");
                    entry(b, T::Regular, "x/d/out", "", b"x");
                }),
            ),
            ("hard", "outside", Box::new(|b| entry(b, T::Link, "x/h", "/etc/hostname", b""))),
            ("fifo", "no file", Box::new(|b| entry(b, T::Fifo, "x/p", "", b""))),
            ("twice", "twice", Box::new(|b| entry(b, T::Regular, "x/theme.toml", "", b"x"))),
            ("bytes", "MB", Box::new(|b| entry(b, T::Regular, "x/big", "", &[0; 200_000]))),
            ("files", "20 files", Box::new(|b| (0..30).for_each(|n| entry(b, T::Regular, &format!("x/{n}"), "", b"")))),
        ];
        for (name, why, fill) in cases {
            let file = tar_of(tmp.path(), name, fill);
            let dir = tmp.path().join("in").join(name);
            let said = unpack(&file, Format::Tar, &dir, Path::new("x"), SMALL).expect_err(name).to_string();
            let written = |p: &str| tmp.path().join(p).symlink_metadata().is_ok();
            assert!(!written("out") && !written("in/out"), "{name}");
            assert!(said.contains(why), "{name}: {said}");
        }
        let fine = tar_of(tmp.path(), "fine", |b| {
            entry(b, T::Symlink, "x/pages/l", "../theme.toml", b"");
            entry(b, T::Link, "x/h", "x/theme.toml", b"");
        });
        let dir = tmp.path().join("in/fine");
        unpack(&fine, Format::Tar, &dir, Path::new("x"), SMALL).unwrap();
        assert_eq!(std::fs::read(dir.join("x/pages/l")).unwrap(), b"api=2\n");
        assert_eq!(std::fs::read(dir.join("x/h")).unwrap(), b"api=2\n");
    }

    #[test]
    fn a_zip_is_held_to_what_it_unpacks_to_and_not_to_what_it_announces() {
        use std::io::Write;
        let tmp = tempfile::tempdir().unwrap();
        let file = tmp.path().join("bomb.zip");
        let mut z = zip::ZipWriter::new(std::fs::File::create(&file).unwrap());
        let options = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
        z.start_file("theme.toml", options).unwrap();
        z.write_all(b"api=2\n").unwrap();
        z.start_file("big", options).unwrap();
        z.write_all(&vec![0; 300_000]).unwrap();
        z.finish().unwrap();
        assert!(peek(&file, Format::Zip, SMALL).err().is_some_and(|e| e.to_string().contains("MB")));
        assert!(peek(&file, Format::Zip, CAPS).is_ok_and(|p| p.kind == "theme"));
        let mut bytes = std::fs::read(&file).unwrap();
        let real = 300_000u32.to_le_bytes();
        for at in (0..bytes.len() - 4).filter(|&i| bytes[i..i + 4] == real).collect::<Vec<_>>() {
            bytes[at..at + 4].copy_from_slice(&10u32.to_le_bytes());
        }
        std::fs::write(&file, bytes).unwrap();
        assert!(peek(&file, Format::Zip, SMALL).is_err(), "announced as 10 bytes");
    }
}
