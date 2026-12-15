use std::path::{Path, PathBuf};

pub const PALETTE: [(&str, &str, [u8; 3]); 10] = [
    ("blue", "Blue", [0, 0, 255]),
    ("red", "Red", [255, 0, 0]),
    ("green", "Green", [0, 255, 0]),
    ("pink", "Pink", [255, 0, 128]),
    ("white", "White", [255, 255, 255]),
    ("orange", "Orange", [255, 90, 0]),
    ("yellow", "Yellow", [255, 200, 0]),
    ("purple", "Purple", [140, 0, 255]),
    ("cyan", "Cyan", [0, 220, 255]),
    ("off", "Off", [0, 0, 0]),
];

pub const BRIGHTNESS: [u8; 3] = [25, 60, 100];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Light {
    pub color: [u8; 3],
    pub percent: u8,
}

impl Light {
    pub fn stored(&self) -> String {
        format!("{:02x}{:02x}{:02x}/{}", self.color[0], self.color[1], self.color[2], self.percent)
    }

    pub fn parse_stored(text: &str) -> Option<Light> {
        let (hex, percent) = text.split_once('/')?;
        Some(Light { color: parse_color(hex)?, percent: percent.parse::<u8>().ok().filter(|p| *p <= 100)? })
    }

    pub fn hex(&self) -> String {
        format!("{:02x}{:02x}{:02x}", self.color[0], self.color[1], self.color[2])
    }
}

pub fn parse_color(text: &str) -> Option<[u8; 3]> {
    let text = text.trim().to_ascii_lowercase();
    if let Some((_, _, rgb)) = PALETTE.iter().find(|(id, _, _)| *id == text) {
        return Some(*rgb);
    }
    let hex = text.strip_prefix('#').unwrap_or(&text);
    if hex.len() != 6 || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let n = u32::from_str_radix(hex, 16).ok()?;
    Some([(n >> 16) as u8, (n >> 8) as u8, n as u8])
}

/// A pad's key in `[controller.light]`: its kernel uniq (the MAC, over a cable too), which survives a replug; None for a pad without one.
pub fn key_of(uniq: &str) -> Option<String> {
    let key: String = uniq.trim().to_ascii_lowercase().chars().map(|c| if c.is_ascii_alphanumeric() { c } else { '-' }).collect();
    (!key.is_empty()).then_some(key)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Lightbar {
    /// a DualSense's `inputN:rgb:indicator`: `multi_intensity` is the colour, `brightness` scales it
    Multi(PathBuf),
    /// a DualShock 4's red, green, blue and the on/off global LEDs, named `inputN:<colour>` by hid-playstation and `<HID device>:<colour>` by older kernels' hid-sony
    Split { red: PathBuf, green: PathBuf, blue: PathBuf, global: PathBuf },
}

fn is_input_name(owner: &str) -> bool {
    owner.strip_prefix("input").is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
}

pub fn find(device: &Path) -> Option<Lightbar> {
    let names: Vec<String> = std::fs::read_dir(device.join("leds")).ok()?.flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect();
    let leds = device.join("leds");
    if let Some(n) = names.iter().find(|n| n.ends_with(":rgb:indicator")) {
        return Some(Lightbar::Multi(leds.join(n)));
    }
    let hid = device.file_name()?.to_string_lossy().into_owned();
    let of = |color: &str| {
        names
            .iter()
            .find(|n| n.strip_suffix(color).and_then(|rest| rest.strip_suffix(':')).is_some_and(|owner| owner == hid || is_input_name(owner)))
            .map(|n| leds.join(n))
    };
    Some(Lightbar::Split { red: of("red")?, green: of("green")?, blue: of("blue")?, global: of("global")? })
}

impl Lightbar {
    fn files(&self) -> Vec<PathBuf> {
        match self {
            Lightbar::Multi(dir) => vec![dir.join("multi_intensity"), dir.join("brightness")],
            Lightbar::Split { red, green, blue, global } => [red, green, blue, global].iter().map(|d| d.join("brightness")).collect(),
        }
    }

    /// Whether this process may write the LED files: without the udev rule they belong to root.
    pub fn writable(&self) -> bool {
        self.files().iter().all(|f| rustix::fs::access(f, rustix::fs::Access::WRITE_OK).is_ok())
    }

    pub fn set(&self, light: Light) -> std::io::Result<()> {
        let scale = |c: u8| (u32::from(c) * u32::from(light.percent) / 100) as u8;
        match self {
            Lightbar::Multi(dir) => {
                std::fs::write(dir.join("multi_intensity"), format!("{} {} {}", light.color[0], light.color[1], light.color[2]))?;
                std::fs::write(dir.join("brightness"), (u32::from(light.percent) * 255 / 100).to_string())
            }
            Lightbar::Split { red, green, blue, global } => {
                for (dir, c) in [(red, light.color[0]), (green, light.color[1]), (blue, light.color[2])] {
                    std::fs::write(dir.join("brightness"), scale(c).to_string())?;
                }
                std::fs::write(global.join("brightness"), "1")
            }
        }
    }

    pub fn read(&self) -> Option<Light> {
        let num = |p: PathBuf| std::fs::read_to_string(p).ok()?.trim().parse::<u32>().ok();
        match self {
            Lightbar::Multi(dir) => {
                let rgb: Vec<u8> = std::fs::read_to_string(dir.join("multi_intensity")).ok()?.split_whitespace().filter_map(|n| n.parse().ok()).collect();
                let brightness = num(dir.join("brightness"))?;
                Some(Light { color: [*rgb.first()?, *rgb.get(1)?, *rgb.get(2)?], percent: (brightness * 100 / 255).min(100) as u8 })
            }
            Lightbar::Split { red, green, blue, .. } => {
                let c = |d: &PathBuf| num(d.join("brightness")).map(|n| n.min(255) as u8);
                Some(Light { color: [c(red)?, c(green)?, c(blue)?], percent: 100 })
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn led(dir: &Path, name: &str, files: &[(&str, &str)]) {
        let d = dir.join("leds").join(name);
        std::fs::create_dir_all(&d).unwrap();
        for (f, v) in files {
            std::fs::write(d.join(f), v).unwrap();
        }
    }

    #[test]
    fn colours_come_by_name_or_hex() {
        assert_eq!(parse_color("Pink"), Some([255, 0, 128]));
        assert_eq!(parse_color("#ff6600"), Some([255, 102, 0]));
        assert_eq!(parse_color("00FF7f"), Some([0, 255, 127]));
        assert_eq!(parse_color("mauve"), None);
        assert_eq!(parse_color("#12345"), None);
    }

    #[test]
    fn a_stored_light_round_trips() {
        let l = Light { color: [255, 102, 0], percent: 60 };
        assert_eq!(l.stored(), "ff6600/60");
        assert_eq!(Light::parse_stored("ff6600/60"), Some(l));
        assert_eq!(Light::parse_stored("ff6600/160"), None);
        assert_eq!(Light::parse_stored("ff6600"), None);
    }

    #[test]
    fn a_pads_key_is_its_address() {
        assert_eq!(key_of("AA:bb:cc:00:11:22").as_deref(), Some("aa-bb-cc-00-11-22"));
        assert_eq!(key_of(""), None);
    }

    #[test]
    fn a_dualsense_lightbar_takes_the_colour_then_the_brightness() {
        let dev = tempfile::tempdir().unwrap();
        assert_eq!(find(dev.path()), None, "no LEDs: not a lightbar pad");
        led(dev.path(), "input7:white:player-1", &[("brightness", "0")]);
        assert_eq!(find(dev.path()), None, "player LEDs alone are no lightbar");
        led(dev.path(), "input7:rgb:indicator", &[("multi_intensity", "0 0 255"), ("brightness", "255"), ("multi_index", "red green blue")]);
        let bar = find(dev.path()).unwrap();
        assert!(bar.writable());
        bar.set(Light { color: [255, 0, 128], percent: 60 }).unwrap();
        let d = dev.path().join("leds/input7:rgb:indicator");
        assert_eq!(std::fs::read_to_string(d.join("multi_intensity")).unwrap(), "255 0 128");
        assert_eq!(std::fs::read_to_string(d.join("brightness")).unwrap(), "153");
        assert_eq!(bar.read(), Some(Light { color: [255, 0, 128], percent: 60 }));
    }

    /// A DualShock 4's HID device in sysfs, its LEDs named the way `owner` says.
    fn dualshock_4(owner: &str) -> (tempfile::TempDir, PathBuf) {
        let root = tempfile::tempdir().unwrap();
        let dev = root.path().join("0003:054C:05C4.0007");
        for c in ["red", "green", "blue", "global"] {
            led(&dev, &format!("{owner}:{c}"), &[("brightness", "0")]);
        }
        (root, dev)
    }

    #[test]
    fn a_dualshock_4_lightbar_takes_each_channel_scaled_under_either_drivers_names() {
        // drivers/hid/hid-playstation.c ps_led_register ("%s:%s", input device name + colour); hid-sony.c sony_leds_init used dev_name(hdev) before it dropped the DS4
        for owner in ["input9", "0003:054C:05C4.0007"] {
            let (_root, dev) = dualshock_4(owner);
            led(&dev, "input9:white:player-1", &[("brightness", "0")]);
            let bar = find(&dev).unwrap_or_else(|| panic!("{owner}: no lightbar found"));
            bar.set(Light { color: [200, 100, 0], percent: 50 }).unwrap();
            let v = |c: &str| std::fs::read_to_string(dev.join("leds").join(format!("{owner}:{c}")).join("brightness")).unwrap();
            assert_eq!((v("red").as_str(), v("green").as_str(), v("blue").as_str(), v("global").as_str()), ("100", "50", "0", "1"), "{owner}");
        }
    }

    #[test]
    fn leds_another_device_owns_are_no_dualshock_4_lightbar() {
        let (_root, dev) = dualshock_4("0003:054C:0268.0001");
        assert_eq!(find(&dev), None, "named for some other HID device");
        let (_root, dev) = dualshock_4("input9");
        std::fs::remove_dir_all(dev.join("leds/input9:global")).unwrap();
        assert_eq!(find(&dev), None, "a Move-like set without the global LED");
    }
}
