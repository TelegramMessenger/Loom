use super::Picture;
use windows::Win32::{
    Foundation::{HWND, LPARAM, POINT, RECT, WPARAM},
    Graphics::{
        Dwm::{DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute},
        Gdi::{
            BITMAP, CreateCompatibleBitmap, CreateCompatibleDC, DeleteDC, GetDC, GetObjectW, HALFTONE, HBITMAP, HDC, HGDIOBJ,
            MONITOR_DEFAULTTONEAREST, MonitorFromWindow, ReleaseDC, SRCCOPY, SelectObject, SetStretchBltMode, StretchBlt,
        },
    },
    Storage::Xps::{PRINT_WINDOW_FLAGS, PrintWindow},
    UI::{
        HiDpi::{
            DPI_AWARENESS_CONTEXT, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, DPI_AWARENESS_PER_MONITOR_AWARE,
            GetAwarenessFromDpiAwarenessContext, GetDpiForMonitor, GetDpiForWindow, GetWindowDpiAwarenessContext, MDT_EFFECTIVE_DPI,
            SetThreadDpiAwarenessContext,
        },
        WindowsAndMessaging::{
            CURSOR_SHOWING, CURSORINFO, DI_NORMAL, DrawIconEx, GA_ROOT, GetAncestor, GetCursorInfo, GetIconInfo, GetWindowRect, ICONINFO,
            IsIconic, IsWindow, IsWindowVisible, PW_RENDERFULLCONTENT, SMTO_ABORTIFHUNG, SendMessageTimeoutW, WM_NULL, WindowFromPoint,
        },
    },
};
use windows::core::{Owned, Result};

const MOST_PIXELS: i64 = 1 << 26;

fn scaled(value: i32, to: i32, of: i32) -> i32 {
    (i64::from(value) * i64::from(to) / i64::from(of)) as i32
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Area {
    left: i32,
    top: i32,
    width: i32,
    height: i32,
}

impl Area {
    pub fn new(left: i32, top: i32, right: i32, bottom: i32) -> Option<Self> {
        let width = right.checked_sub(left).filter(|width| *width > 0)?;
        let height = bottom.checked_sub(top).filter(|height| *height > 0)?;
        Some(Self { left, top, width, height })
    }

    pub fn size(self) -> (i32, i32) {
        (self.width, self.height)
    }

    fn of(bounds: RECT) -> Option<Self> {
        Self::new(bounds.left, bounds.top, bounds.right, bounds.bottom)
    }

    fn within(self, other: Self) -> Option<Self> {
        let right = self.left.checked_add(self.width)?.min(other.left.checked_add(other.width)?);
        let bottom = self.top.checked_add(self.height)?.min(other.top.checked_add(other.height)?);
        Self::new(self.left.max(other.left), self.top.max(other.top), right, bottom)
    }

    fn drawn_in(self, window: Self, canvas: (i32, i32)) -> Self {
        let across = |value| scaled(value, canvas.0, window.width);
        let down = |value| scaled(value, canvas.1, window.height);
        Self {
            left: across(self.left - window.left),
            top: down(self.top - window.top),
            width: across(self.width).max(1),
            height: down(self.height).max(1),
        }
    }
}

struct Screen(HDC);

impl Drop for Screen {
    fn drop(&mut self) {
        unsafe { ReleaseDC(None, self.0) };
    }
}

struct Canvas {
    context: HDC,
    bitmap: Owned<HBITMAP>,
    former: HGDIOBJ,
}

impl Drop for Canvas {
    fn drop(&mut self) {
        unsafe {
            SelectObject(self.context, self.former);
            let _ = DeleteDC(self.context);
        }
    }
}

impl Canvas {
    fn new(screen: &Screen, (width, height): (i32, i32)) -> Option<Self> {
        if width <= 0 || height <= 0 || i64::from(width) * i64::from(height) > MOST_PIXELS {
            return None;
        }
        let canvas = unsafe {
            let bitmap = Owned::new(CreateCompatibleBitmap(screen.0, width, height));
            let context = CreateCompatibleDC(Some(screen.0));
            Self { context, former: SelectObject(context, (*bitmap).into()), bitmap }
        };
        (!canvas.former.is_invalid()).then_some(canvas)
    }

    fn fill(&self, size: (i32, i32), source: HDC, area: Area) -> bool {
        unsafe {
            SetStretchBltMode(self.context, HALFTONE);
            StretchBlt(self.context, 0, 0, size.0, size.1, Some(source), area.left, area.top, area.width, area.height, SRCCOPY).as_bool()
        }
    }

    fn draw_cursor(&self, size: (i32, i32), area: Area, window: Option<HWND>) -> Result<()> {
        let mut cursor = CURSORINFO { cbSize: size_of::<CURSORINFO>() as u32, ..Default::default() };
        unsafe { GetCursorInfo(&mut cursor)? };
        let POINT { x, y } = cursor.ptScreenPos;
        let is_over = window.is_none_or(|window| unsafe { GetAncestor(WindowFromPoint(cursor.ptScreenPos), GA_ROOT) } == window);
        if cursor.flags != CURSOR_SHOWING || !is_over {
            return Ok(());
        }
        let mut icon = ICONINFO::default();
        let mut details = BITMAP::default();
        let (_mask, color) = unsafe {
            GetIconInfo(cursor.hCursor.into(), &mut icon)?;
            (Owned::new(icon.hbmMask), Owned::new(icon.hbmColor))
        };
        unsafe { GetObjectW(icon.hbmMask.into(), size_of::<BITMAP>() as i32, Some((&raw mut details).cast())) };
        let height = if color.is_invalid() { details.bmHeight / 2 } else { details.bmHeight };
        let across = |value| scaled(value, size.0, area.width);
        let down = |value| scaled(value, size.1, area.height);
        let (left, top) = (across(x - area.left - icon.xHotspot as i32), down(y - area.top - icon.yHotspot as i32));
        unsafe {
            DrawIconEx(
                self.context,
                left,
                top,
                cursor.hCursor.into(),
                across(details.bmWidth).max(1),
                down(height).max(1),
                0,
                None,
                DI_NORMAL,
            )
        }
    }

    fn picture(self) -> Option<Picture> {
        unsafe { SelectObject(self.context, self.former) };
        Picture::read(*self.bitmap).ok()
    }
}

struct Awareness(DPI_AWARENESS_CONTEXT);

impl Drop for Awareness {
    fn drop(&mut self) {
        if !self.0.0.is_null() {
            unsafe { SetThreadDpiAwarenessContext(self.0) };
        }
    }
}

pub fn in_physical_pixels<T>(work: impl FnOnce() -> T) -> T {
    let _former = Awareness(unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) });
    work()
}

pub fn is_open(window: u64) -> bool {
    unsafe { IsWindow(Some(HWND(window as _))) }.as_bool()
}

pub fn answers(window: u64, milliseconds: u32) -> bool {
    if !is_open(window) {
        return false;
    }
    unsafe { SendMessageTimeoutW(HWND(window as _), WM_NULL, WPARAM(0), LPARAM(0), SMTO_ABORTIFHUNG, milliseconds, None) }.0 != 0
}

fn bounds(window: HWND) -> Option<Area> {
    let mut bounds = RECT::default();
    unsafe { GetWindowRect(window, &mut bounds) }.ok().and_then(|()| Area::of(bounds))
}

pub fn window_area(window: u64) -> Option<Area> {
    let window = HWND(window as _);
    if unsafe { IsIconic(window).as_bool() || !IsWindowVisible(window).as_bool() } {
        return None;
    }
    let mut frame = RECT::default();
    let read = unsafe { DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, (&raw mut frame).cast(), size_of::<RECT>() as u32) };
    if read.is_ok() { Area::of(frame) } else { bounds(window) }
}

pub fn screen_picture(area: Area, size: (i32, i32), cursor: bool) -> Option<Picture> {
    let screen = Screen(unsafe { GetDC(None) });
    let canvas = Canvas::new(&screen, size)?;
    if !canvas.fill(size, screen.0, area) {
        return None;
    }
    if cursor {
        let _ = canvas.draw_cursor(size, area, None);
    }
    canvas.picture()
}

fn canvas_size(window: HWND, bounds: Area) -> (i32, i32) {
    let mut dpi = (0, 0);
    let known = unsafe { GetDpiForMonitor(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), MDT_EFFECTIVE_DPI, &mut dpi.0, &mut dpi.1) };
    let (own, awareness) = unsafe { (GetDpiForWindow(window), GetAwarenessFromDpiAwarenessContext(GetWindowDpiAwarenessContext(window))) };
    if known.is_err() || dpi.0 == 0 || own == 0 || awareness == DPI_AWARENESS_PER_MONITOR_AWARE {
        return bounds.size();
    }
    let drawn = |value| scaled(value, own as i32, dpi.0 as i32).max(1);
    (drawn(bounds.width), drawn(bounds.height))
}

pub fn window_picture(window: u64, area: Area, size: (i32, i32), cursor: bool) -> Option<Picture> {
    let window = HWND(window as _);
    let bounds = bounds(window)?;
    let area = area.within(bounds)?;
    let screen = Screen(unsafe { GetDC(None) });
    let full = canvas_size(window, bounds);
    let printed = Canvas::new(&screen, full)?;
    let canvas = Canvas::new(&screen, size)?;
    let is_printed = unsafe { PrintWindow(window, printed.context, PRINT_WINDOW_FLAGS(PW_RENDERFULLCONTENT)) }.as_bool();
    if !is_printed || !canvas.fill(size, printed.context, area.drawn_in(bounds, full)) {
        return None;
    }
    if cursor {
        let _ = canvas.draw_cursor(size, area, Some(window));
    }
    canvas.picture()
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::Win32::{
        Foundation::COLORREF,
        Graphics::Gdi::SetPixel,
        UI::HiDpi::{AreDpiAwarenessContextsEqual, DPI_AWARENESS_CONTEXT_UNAWARE, GetThreadDpiAwarenessContext},
    };

    #[test]
    fn a_part_is_scaled_in_its_own_colours() {
        let screen = Screen(unsafe { GetDC(None) });
        let painted = Canvas::new(&screen, (8, 16)).unwrap();
        for (x, y) in (0..128).map(|place| (place % 8, place / 8)) {
            let colour = [[0xffffff, 0x112233], [0xffffff, 0x445566]][y as usize / 8][x as usize / 4];
            assert_eq!(unsafe { SetPixel(painted.context, x, y, COLORREF(colour)) }, COLORREF(colour));
        }
        let canvas = Canvas::new(&screen, (2, 8)).unwrap();
        assert!(canvas.fill((2, 8), painted.context, Area { left: 4, top: 0, width: 4, height: 16 }));
        let picture = canvas.picture().unwrap();
        assert_eq!((picture.width, picture.height), (2, 8));
        let row = |row: usize| [0, 4].map(|pixel| picture.pixels[row * 8 + pixel..][..3].to_vec());
        assert_eq!([row(0), row(7)], [[0x33, 0x22, 0x11], [0x66, 0x55, 0x44]].map(|colour| [colour.to_vec(), colour.to_vec()]));
        assert!([(8193, 8192), (0, 8), (8, -8)].into_iter().all(|size| Canvas::new(&screen, size).is_none()));
    }

    #[test]
    fn a_window_that_moved_away_has_no_picture() {
        let area = |left, top, right, bottom| Area::new(left, top, right, bottom).unwrap();
        let shown = area(100, 100, 1300, 900);
        assert_eq!(shown.within(area(-32000, -32000, -31840, -31972)), None);
        assert_eq!(shown.within(area(92, 100, 1308, 908)), Some(shown));
        assert_eq!(shown.within(area(100, 100, 300, 200)), Some(area(100, 100, 300, 200)));
        assert_eq!(Area::new(5, 5, 5, 9), None);
        assert_eq!(Area::new(-2_000_000_000, 0, 2_000_000_000, 10), None);
        assert_eq!(Area { left: i32::MAX, top: 0, width: 1, height: 1 }.within(shown), None);
    }

    #[test]
    fn a_part_of_a_window_is_found_at_the_size_it_is_drawn_in() {
        let window = Area { left: 92, top: 100, width: 1216, height: 808 };
        let frame = Area { left: 100, top: 100, width: 1200, height: 800 };
        assert_eq!(frame.drawn_in(window, (1216, 808)), Area { left: 8, top: 0, width: 1200, height: 800 });
        assert_eq!(frame.drawn_in(window, (608, 404)), Area { left: 4, top: 0, width: 600, height: 400 });
        assert_eq!(Area { width: 1, height: 1, ..frame }.drawn_in(window, (608, 404)), Area { left: 4, top: 0, width: 1, height: 1 });
    }

    #[test]
    fn work_in_physical_pixels_leaves_the_thread_as_it_was() {
        std::thread::spawn(|| {
            let is = |context| unsafe { AreDpiAwarenessContextsEqual(GetThreadDpiAwarenessContext(), context) }.as_bool();
            unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_UNAWARE) };
            assert!(is(DPI_AWARENESS_CONTEXT_UNAWARE));
            assert!(in_physical_pixels(|| is(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)));
            assert!(is(DPI_AWARENESS_CONTEXT_UNAWARE));
        })
        .join()
        .unwrap();
    }
}
