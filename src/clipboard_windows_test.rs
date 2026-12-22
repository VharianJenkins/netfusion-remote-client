// NetFusion Remote: Bilder aus der Windows-Zwischenablage. Gültige bleiben gleich, unvollständige
// und falsch bemaßte werden abgelehnt.
use arboard::{Clipboard, ClipboardData, ClipboardFormat, Error, ImageData};
use std::{ffi::c_void, ptr, thread::sleep, time::Duration};

const CF_DIBV5: u32 = 17;
const GMEM_MOVEABLE: u32 = 2;

#[link(name = "user32")]
extern "system" {
    fn OpenClipboard(owner: *mut c_void) -> i32;
    fn EmptyClipboard() -> i32;
    fn SetClipboardData(format: u32, data: *mut c_void) -> *mut c_void;
    fn CloseClipboard() -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn GlobalAlloc(flags: u32, size: usize) -> *mut c_void;
    fn GlobalLock(data: *mut c_void) -> *mut c_void;
    fn GlobalUnlock(data: *mut c_void) -> i32;
}

/// BITMAPV5HEADER mit 32 Bit je Bildpunkt, dahinter die Bildpunkte als BGRA
fn dibv5(width: i32, height: i32, planes: u16, pixels: &[u8]) -> Vec<u8> {
    let mut data = Vec::new();
    data.extend(124u32.to_le_bytes());
    data.extend(width.to_le_bytes());
    data.extend(height.to_le_bytes());
    data.extend(planes.to_le_bytes());
    data.extend(32u16.to_le_bytes());
    // BI_BITFIELDS, Größe, Auflösung und Palette, dann die Masken für R, G, B und A
    for value in [3, 0, 0, 0, 0, 0, 0xff_0000, 0xff00, 0xff, 0xff00_0000u32] {
        data.extend(value.to_le_bytes());
    }
    data.extend(0x7352_4742u32.to_le_bytes()); // LCS_sRGB
    data.resize(108, 0);
    data.extend(4u32.to_le_bytes()); // LCS_GM_IMAGES
    data.resize(124, 0);
    data.extend(pixels);
    data
}

fn copy(data: &[u8]) {
    unsafe {
        assert!((0..50).any(|_| {
            let open = OpenClipboard(ptr::null_mut()) != 0;
            if !open {
                sleep(Duration::from_millis(20));
            }
            open
        }));
        EmptyClipboard();
        let memory = GlobalAlloc(GMEM_MOVEABLE, data.len());
        let target = GlobalLock(memory) as *mut u8;
        assert!(!target.is_null());
        ptr::copy_nonoverlapping(data.as_ptr(), target, data.len());
        GlobalUnlock(memory);
        let placed = !SetClipboardData(CF_DIBV5, memory).is_null();
        CloseClipboard();
        assert!(placed);
    }
}

/// Breite, Höhe und Bildpunkte als RGBA, wie sie an die Gegenseite gehen
fn paste() -> Option<(usize, usize, Vec<u8>)> {
    let mut clipboard = Clipboard::new().unwrap();
    for _ in 0..50 {
        match clipboard.get_formats(&[ClipboardFormat::ImageRgba]) {
            Err(Error::ClipboardOccupied) => sleep(Duration::from_millis(20)),
            Err(_) => return None,
            Ok(data) => {
                return data.into_iter().find_map(|d| match d {
                    ClipboardData::Image(ImageData::Rgba(image)) => {
                        Some((image.width, image.height, image.bytes.to_vec()))
                    }
                    _ => None,
                })
            }
        }
    }
    panic!("Die Zwischenablage ist belegt");
}

// Ein Test für alles, weil es nur eine Zwischenablage gibt
#[test]
fn bilder_der_zwischenablage_werden_geprueft() {
    let valid = dibv5(2, 1, 1, &[30, 20, 10, 255, 60, 50, 40, 255]);
    copy(&valid);
    assert_eq!(paste(), Some((2, 1, vec![10, 20, 30, 255, 40, 50, 60, 255])));

    let own: Vec<u8> = (0..16).map(|i| if i % 4 == 3 { 255 } else { i * 10 }).collect();
    let image = ClipboardData::Image(ImageData::rgba(2, 2, own.clone().into()));
    Clipboard::new().unwrap().set_formats(&[image]).unwrap();
    assert_eq!(paste(), Some((2, 2, own)));

    let row = [128; 16];
    for (name, broken) in [
        ("Zeilen fehlen", dibv5(4, 4, 1, &row)),
        ("breiter als die Daten", dibv5(64, 1, 1, &row)),
        ("ohne Farbebene", dibv5(4, 1, 0, &row)),
        ("negative Breite", dibv5(-4, 1, 1, &row)),
    ] {
        copy(&broken);
        assert_eq!(paste().map(|(w, h, _)| (w, h)), None, "{name}");
    }

    copy(&valid);
    assert!(paste().is_some(), "Danach geht ein gültiges Bild wieder");
}
