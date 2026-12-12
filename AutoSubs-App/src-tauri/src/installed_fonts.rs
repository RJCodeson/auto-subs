use serde::Serialize;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct InstalledFont {
    family: String,
    styles: Vec<String>,
}

fn u16be(data: &[u8], at: usize) -> Option<usize> {
    Some(u16::from_be_bytes(data.get(at..at + 2)?.try_into().ok()?) as usize)
}

fn u32be(data: &[u8], at: usize) -> Option<usize> {
    Some(u32::from_be_bytes(data.get(at..at + 4)?.try_into().ok()?) as usize)
}

// Resolve lists OpenType typographic family/style (name IDs 16/17). Windows'
// registry and GDI often report the older full face name instead; for example
// "Pricedown Black" is family "Pricedown" with style "Black" in Resolve.
fn font_names(data: &[u8], face: usize) -> Option<(String, String)> {
    let tables = u16be(data, face + 4)?;
    let mut name_offset = None;
    for index in 0..tables {
        let at = face.checked_add(12 + index * 16)?;
        if data.get(at..at + 4)? == b"name" {
            // In a TTC, table offsets are relative to the collection file,
            // while the face's table directory begins at `face`.
            name_offset = Some(u32be(data, at + 8)?);
            break;
        }
    }
    let table = name_offset?;
    let count = u16be(data, table + 2)?;
    let strings = table.checked_add(u16be(data, table + 4)?)?;
    let mut names: [Option<String>; 4] = [None, None, None, None];
    for index in 0..count {
        let at = table.checked_add(6 + index * 12)?;
        let platform = u16be(data, at)?;
        let id = u16be(data, at + 6)?;
        let slot = match id { 1 => 0, 2 => 1, 16 => 2, 17 => 3, _ => continue };
        if names[slot].is_some() || (platform != 0 && platform != 3) { continue; }
        let length = u16be(data, at + 8)?;
        let start = strings.checked_add(u16be(data, at + 10)?)?;
        let bytes = data.get(start..start.checked_add(length)?)?;
        if bytes.len() % 2 != 0 { continue; }
        let utf16: Vec<u16> = bytes.chunks_exact(2).map(|pair| u16::from_be_bytes([pair[0], pair[1]])).collect();
        let value = String::from_utf16_lossy(&utf16);
        if !value.trim().is_empty() { names[slot] = Some(value); }
    }
    Some((names[2].take().or(names[0].take())?,
          names[3].take().or(names[1].take()).unwrap_or_else(|| "Regular".into())))
}

fn faces(data: &[u8]) -> Vec<(String, String)> {
    let offsets: Vec<usize> = if data.starts_with(b"ttcf") {
        let count = u32be(data, 8).unwrap_or(0).min(256);
        (0..count).filter_map(|i| u32be(data, 12 + i * 4)).collect()
    } else { vec![0] };
    offsets.into_iter().filter_map(|offset| font_names(data, offset)).collect()
}

#[tauri::command]
pub fn list_installed_fonts() -> Result<Vec<InstalledFont>, String> {
    #[cfg(target_os = "windows")]
    {
        use std::collections::{BTreeMap, HashSet};
        use std::path::PathBuf;
        use winreg::{enums::*, RegKey};

        let font_dir = PathBuf::from(std::env::var_os("WINDIR").unwrap_or_else(|| "C:\\Windows".into()))
            .join("Fonts");
        let mut families: BTreeMap<String, InstalledFont> = BTreeMap::new();
        let mut visited = HashSet::new();
        for root in [RegKey::predef(HKEY_LOCAL_MACHINE), RegKey::predef(HKEY_CURRENT_USER)] {
            let Ok(key) = root.open_subkey("SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Fonts") else { continue };
            for entry in key.enum_values().flatten() {
                let Ok(filename) = key.get_value::<String, _>(&entry.0) else { continue };
                let path = PathBuf::from(&filename);
                let path = if path.is_absolute() { path } else { font_dir.join(path) };
                if !visited.insert(path.clone()) { continue; }
                let Ok(data) = std::fs::read(path) else { continue };
                for (family, style) in faces(&data) {
                    let item = families.entry(family.to_lowercase()).or_insert_with(|| InstalledFont {
                        family, styles: Vec::new(),
                    });
                    if !item.styles.iter().any(|old| old.eq_ignore_ascii_case(&style)) {
                        item.styles.push(style);
                    }
                }
            }
        }
        if families.is_empty() { return Err("No installed font families were found".into()); }
        Ok(families.into_values().collect())
    }

    #[cfg(not(target_os = "windows"))]
    { Ok(Vec::new()) }
}
