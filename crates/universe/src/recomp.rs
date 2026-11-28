use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use crate::{Error, Result};

/// An N64Recomp port: N64ModernRuntime takes the dump it plays from `<folder>/<game_id>.z64`, so its ROM picker never shows.
#[derive(Debug)]
pub struct Recomp {
    pub runner: &'static str,
    pub game: &'static str,
    /// The runtime's `program_id`: `~/.config/<folder>` unless `APP_FOLDER_PATH` or a `portable.txt` in its working directory says otherwise.
    pub folder: &'static str,
    pub game_id: &'static str,
    /// At 0x20 of the big-endian dump.
    pub internal_name: &'static str,
    /// XXH3-64, unseeded, of the big-endian dump padded to 4 bytes: the runtime deletes a stored ROM that hashes otherwise.
    pub rom_hash: u64,
    /// ludusavi's manifest title, or the name a backup is filed under where the manifest has none.
    pub saves: &'static str,
    /// `--game <mod_game_id>` boots straight in where the runtime reads it; a release that predates it ignores unknown flags.
    pub args: &'static [&'static str],
}

pub const RECOMPS: &[Recomp] = &[
    Recomp {
        runner: "zelda64recomp",
        game: "The Legend of Zelda: Majora's Mask (USA)",
        folder: "Zelda64Recompiled",
        game_id: "mm.n64.us.1.0",
        internal_name: "ZELDA MAJORA'S MASK",
        rom_hash: 0xEF18_B4A9_E238_6169,
        saves: "The Legend of Zelda: Majora's Mask (Zelda 64: Recompiled)",
        args: &["--game", "mm"],
    },
    Recomp {
        runner: "banjorecomp",
        game: "Banjo-Kazooie (USA)",
        folder: "BanjoRecompiled",
        game_id: "bk.n64.us.1.0",
        internal_name: "Banjo-Kazooie",
        rom_hash: 0x1B67_585D_56E0_7F8C,
        saves: "Banjo-Kazooie (Banjo: Recompiled)",
        args: &["--game", "bk"],
    },
    Recomp {
        runner: "starfox64recomp",
        game: "Star Fox 64 (USA, Rev 1)",
        folder: "Starfox64Recompiled",
        game_id: "sf64.n64.us.1.1",
        internal_name: "STARFOX64",
        rom_hash: 0x163F_D3FC_3813_F54E,
        saves: "Star Fox 64 (Starfox 64: Recompiled)",
        args: &["--game", "sf64"],
    },
    Recomp {
        runner: "mariokart64recomp",
        game: "Mario Kart 64 (USA)",
        folder: "MarioKart64Recompiled",
        game_id: "mk64.us",
        internal_name: "MARIOKART64",
        rom_hash: 0x5457_2403_569B_87C1,
        saves: "Mario Kart 64 (Recompiled)",
        args: &["--game", "mk64"],
    },
    Recomp {
        runner: "dinoplanetrecomp",
        game: "Dinosaur Planet (the prototype)",
        folder: "DinoPlanetRecompiled",
        game_id: "dino",
        internal_name: "DINO PLANET",
        rom_hash: 0xB231_A009_66BE_1430,
        saves: "Dinosaur Planet (Dinosaur Planet: Recompiled)",
        // 0.3.0 skips its launcher with the first; the runtime it moves to takes the second.
        args: &["--skip-launcher", "--game", "dino-planet"],
    },
];

/// The big-endian dump `tests` uses stands in for a real one: no fake can match a real `rom_hash`.
#[cfg(test)]
pub const TEST_ROM_HASH: u64 = 0x4288_6001_B1C4_F0B4;

pub fn of(runner: &str) -> Option<&'static Recomp> {
    RECOMPS.iter().find(|r| r.runner == runner)
}

const Z64: [u8; 4] = [0x80, 0x37, 0x12, 0x40];
/// The largest N64 cartridge.
const MAX_ROM: u64 = 64 << 20;

/// The dump in big-endian order (`.z64`), padded to 4 bytes as the runtime stores it; `None` for a file that is no N64 ROM.
pub fn big_endian(mut rom: Vec<u8>) -> Option<Vec<u8>> {
    rom.resize(rom.len().div_ceil(4) * 4, 0);
    let head: [u8; 4] = rom.get(..4)?.try_into().ok()?;
    let swap: fn(&mut [u8; 4]) = match head {
        h if h == Z64 => |_| {},
        [0x37, 0x80, 0x40, 0x12] => |w| {
            w.swap(0, 1);
            w.swap(2, 3);
        },
        [0x40, 0x12, 0x37, 0x80] => |w| w.reverse(),
        _ => return None,
    };
    rom.as_chunks_mut::<4>().0.iter_mut().for_each(swap);
    Some(rom)
}

fn internal_name(header: &[u8]) -> &[u8] {
    header.get(0x20..0x34).unwrap_or_default()
}

impl Recomp {
    /// Read from the header alone: the version is the hash's to say.
    pub fn plays(&self, rom: &Path) -> bool {
        let mut header = vec![0; 0x40];
        let read = std::fs::File::open(rom).and_then(|mut f| std::io::Read::read_exact(&mut f, &mut header));
        read.is_ok() && big_endian(header).is_some_and(|h| internal_name(&h).starts_with(self.internal_name.as_bytes()))
    }

    fn takes(&self, hash: u64) -> bool {
        #[cfg(test)]
        if hash == TEST_ROM_HASH {
            return true;
        }
        hash == self.rom_hash
    }

    /// The runtime's: `cwd` with a `portable.txt`, else any `APP_FOLDER_PATH` (an empty or relative one under `cwd`), else `$HOME/.config/<folder>`, never `XDG_CONFIG_HOME`.
    pub fn config_dir(&self, cwd: &Path, env: &BTreeMap<String, String>) -> PathBuf {
        if cwd.join("portable.txt").is_file() {
            return cwd.to_path_buf();
        }
        match env.get("APP_FOLDER_PATH") {
            Some(dir) => cwd.join(dir),
            None => env.get("HOME").map_or_else(crate::paths::home, PathBuf::from).join(".config").join(self.folder),
        }
    }

    /// `rom` as the runtime stores it, refused unless it is the one dump this recomp plays.
    pub fn dump(&self, rom: &Path) -> Result<Vec<u8>> {
        let name = crate::runners::spec(self.runner).map_or(self.runner, |s| s.name);
        let size = std::fs::metadata(rom).map_err(|e| Error::Io(format!("{}: {e}", rom.display())))?.len();
        let data = (size <= MAX_ROM).then(|| std::fs::read(rom)).transpose()?.and_then(big_endian);
        let data = data.ok_or_else(|| Error::Invalid(format!("{} is no Nintendo 64 ROM", rom.display())))?;
        if !self.takes(xxhash_rust::xxh3::xxh3_64(&data)) {
            let why = if internal_name(&data).starts_with(self.internal_name.as_bytes()) { "another version" } else { "another game" };
            return Err(Error::Invalid(format!("{} is {why}: {name} plays {} only", rom.display(), self.game)));
        }
        Ok(data)
    }

    /// Writes `data` (`dump`'s) where the runtime takes it from, unless that file already holds it; never over anything else.
    pub fn place(&self, data: &[u8], dir: &Path) -> Result<PathBuf> {
        let stored = dir.join(format!("{}.z64", self.game_id));
        if let Ok(held) = std::fs::read(&stored) {
            if held == data {
                return Ok(stored);
            }
            return Err(Error::Invalid(format!("{} holds another file than this game's ROM: move it away, and Universe puts the ROM there", stored.display())));
        }
        std::fs::create_dir_all(dir)?;
        let part = dir.join(format!(".{}.z64.universe", self.game_id));
        std::fs::write(&part, &data)?;
        let placed = match rustix::fs::renameat_with(rustix::fs::CWD, &part, rustix::fs::CWD, &stored, rustix::fs::RenameFlags::NOREPLACE) {
            // A filesystem without RENAME_NOREPLACE: a hard link refuses an existing file just the same.
            Err(rustix::io::Errno::INVAL) => std::fs::hard_link(&part, &stored),
            renamed => renamed.map_err(std::io::Error::from),
        };
        let _ = std::fs::remove_file(&part);
        placed.map_err(|e| Error::Io(format!("{}: {e}", stored.display())))?;
        Ok(stored)
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// A dump the tests' row takes: the right internal name, `TEST_ROM_HASH` once big-endian; 1 MiB, its order `swap`ped as a `.n64` or `.v64` would be.
    pub(crate) fn fake_rom(internal_name: &str) -> Vec<u8> {
        let mut rom: Vec<u8> = (0..1u32 << 20).map(|i| (i.wrapping_mul(2_654_435_761) >> 24) as u8).collect();
        rom[..4].copy_from_slice(&Z64);
        rom[0x20..0x34].copy_from_slice(format!("{internal_name:<20}").as_bytes());
        rom
    }

    #[test]
    fn every_byte_order_comes_out_big_endian_and_padded_and_the_hash_is_xxh3s() {
        let z64 = fake_rom("ZELDA MAJORA'S MASK");
        let v64: Vec<u8> = z64.chunks(2).flat_map(|w| [w[1], w[0]]).collect();
        let n64: Vec<u8> = z64.chunks(4).flat_map(|w| [w[3], w[2], w[1], w[0]]).collect();
        for (order, dump) in [("z64", &z64), ("v64", &v64), ("n64", &n64)] {
            assert_eq!(big_endian(dump.clone()).as_ref(), Some(&z64), "{order}");
        }
        assert_eq!(big_endian(z64[..10].to_vec()).map(|r| r.len()), Some(12), "padded to 4 bytes");
        assert!(big_endian(b"not a rom at all".to_vec()).is_none());
        // xxhsum -H3 of the same bytes, an implementation of its own.
        assert_eq!(xxhash_rust::xxh3::xxh3_64(&z64), TEST_ROM_HASH);
    }

    #[test]
    fn the_config_dir_is_the_one_the_runtime_resolves_from_its_cwd_and_environment() {
        let zelda = of("zelda64recomp").unwrap();
        let cwd = tempfile::tempdir().unwrap();
        let at = |pairs: &[(&str, &str)]| zelda.config_dir(cwd.path(), &pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect());
        assert_eq!(at(&[("HOME", "/game-home")]), Path::new("/game-home/.config/Zelda64Recompiled"), "the game's own HOME");
        assert_eq!(at(&[("HOME", "/game-home"), ("APP_FOLDER_PATH", "/data")]), Path::new("/data"));
        assert_eq!(at(&[("APP_FOLDER_PATH", "data")]), cwd.path().join("data"), "relative to where it starts");
        assert_eq!(at(&[("HOME", "/game-home"), ("APP_FOLDER_PATH", "")]), cwd.path(), "set but empty");
        std::fs::write(cwd.path().join("portable.txt"), "").unwrap();
        assert_eq!(at(&[("APP_FOLDER_PATH", "/data")]), cwd.path());
    }
}
