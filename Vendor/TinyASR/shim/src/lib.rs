//! The C interface in `include/TinyASR.h`: one recording at a time, one language, no live mode.
//!
//! Every call that reaches the engine runs inside `catch_unwind`. After an internal error the
//! transcription is marked failed and the engine is never entered again.

use std::ffi::{CStr, CString, c_char};
use std::fmt::Write;
use std::panic::{AssertUnwindSafe, catch_unwind};

use tinyasr::{DEFAULT_BEAM, Models, Transcription, Word};

const OK: i32 = 0;
const FAILED: i32 = -1;

pub struct Asr {
    // Declared before `models`, so dropped before it.
    transcription: Option<Transcription<'static>>,
    models: *mut Models,
    out: CString,
    failed: bool,
}

impl Drop for Asr {
    fn drop(&mut self) {
        // After an internal error the engine's state can't be trusted, even to be freed.
        if self.failed {
            std::mem::forget(self.transcription.take());
            return;
        }
        drop(self.transcription.take());
        // SAFETY: made by `Box::into_raw` in `open`, and its only borrower has just been dropped.
        drop(unsafe { Box::from_raw(self.models) });
    }
}

impl Asr {
    fn open(model: &str, vad: &str, language: &str) -> Result<Asr, String> {
        // One thread: the engine's own worker threads would outlive an internal error on one of them.
        let models = Box::into_raw(Box::new(Models::load_file(model, vad)?));
        // SAFETY: freed only in `drop`, after the transcription that borrows it.
        let borrowed: &'static Models = unsafe { &*models };
        match Transcription::new(borrowed, language, DEFAULT_BEAM) {
            Ok(t) => Ok(Asr { transcription: Some(t), models, out: CString::default(), failed: false }),
            Err(e) => {
                // SAFETY: nothing borrows it.
                drop(unsafe { Box::from_raw(models) });
                Err(e)
            }
        }
    }

    /// Runs `work` on the engine. None when it has failed, now or before.
    fn run<T>(&mut self, work: impl FnOnce(&mut Transcription<'static>) -> T) -> Option<T> {
        if self.failed {
            return None;
        }
        let transcription = self.transcription.as_mut()?;
        let result = catch_unwind(AssertUnwindSafe(|| work(transcription))).ok();
        self.failed = result.is_none();
        result
    }
}

fn lines(words: &[Word]) -> CString {
    let mut out = String::new();
    for word in words {
        let text: String = word.text.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
        let _ = writeln!(out, "{:.2}\t{:.2}\t{}\t{}", word.start, word.end, u8::from(word.join), text);
    }
    CString::new(out).unwrap_or_default() // no NUL: control characters were replaced
}

/// # Safety: `p` is NULL or a NUL-terminated string.
unsafe fn text<'a>(p: *const c_char) -> Result<&'a str, String> {
    if p.is_null() {
        return Err("missing argument".into());
    }
    unsafe { CStr::from_ptr(p) }.to_str().map_err(|_| "argument is not UTF-8".into())
}

/// # Safety: `to` is NULL or has room for `length` bytes.
unsafe fn write_reason(reason: &str, to: *mut c_char, length: usize) {
    if to.is_null() || length == 0 {
        return;
    }
    let mut n = reason.len().min(length - 1);
    while !reason.is_char_boundary(n) {
        n -= 1;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(reason.as_ptr(), to.cast(), n);
        *to.add(n) = 0;
    }
}

/// # Safety: the strings are NULL or NUL-terminated; `reason` is NULL or has `reason_length` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn avk_asr_open(
    model_path: *const c_char,
    vad_path: *const c_char,
    language: *const c_char,
    reason: *mut c_char,
    reason_length: usize,
) -> *mut Asr {
    let opened = catch_unwind(|| {
        let (model, vad, language) = unsafe { (text(model_path)?, text(vad_path)?, text(language)?) };
        Asr::open(model, vad, language)
    })
    .unwrap_or_else(|_| Err("internal error while opening the model".into()));
    match opened {
        Ok(asr) => Box::into_raw(Box::new(asr)),
        Err(why) => {
            unsafe { write_reason(&why, reason, reason_length) };
            std::ptr::null_mut()
        }
    }
}

/// # Safety: `asr` is NULL or open; `samples` is NULL or points to `count` floats.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn avk_asr_push(asr: *mut Asr, samples: *const f32, count: usize) -> i32 {
    let Some(asr) = (unsafe { asr.as_mut() }) else { return FAILED };
    if samples.is_null() || count == 0 {
        return if asr.failed { FAILED } else { OK };
    }
    // A sample that is not a number would stay in the voice detector's state for good.
    let samples: Vec<f32> = unsafe { std::slice::from_raw_parts(samples, count) }
        .iter()
        .map(|s| if s.is_finite() { s.clamp(-1.0, 1.0) } else { 0.0 })
        .collect();
    asr.run(|t| t.push(&samples)).map_or(FAILED, |()| OK)
}

/// # Safety: `asr` is NULL or open.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn avk_asr_finish(asr: *mut Asr) -> i32 {
    unsafe { asr.as_mut() }.and_then(|a| a.run(|t| t.finish())).map_or(FAILED, |()| OK)
}

/// # Safety: `asr` is NULL or open.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn avk_asr_next(asr: *mut Asr) -> *const c_char {
    let Some(asr) = (unsafe { asr.as_mut() }) else { return std::ptr::null() };
    match asr.run(|t| t.next().map(|words| lines(&words))) {
        Some(Some(out)) => {
            asr.out = out;
            asr.out.as_ptr()
        }
        _ => std::ptr::null(),
    }
}

/// # Safety: `asr` is NULL or open.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn avk_asr_failed(asr: *const Asr) -> i32 {
    unsafe { asr.as_ref() }.map_or(1, |a| i32::from(a.failed))
}

/// # Safety: `asr` is NULL or open, and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn avk_asr_close(asr: *mut Asr) {
    if !asr.is_null() {
        let asr = unsafe { Box::from_raw(asr) };
        let _ = catch_unwind(AssertUnwindSafe(|| drop(asr)));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn empty(failed: bool) -> Asr {
        Asr { transcription: None, models: std::ptr::null_mut(), out: CString::default(), failed }
    }

    #[test]
    fn null_is_refused_everywhere() {
        unsafe {
            let null = std::ptr::null_mut();
            assert_eq!(avk_asr_push(null, [0.0].as_ptr(), 1), FAILED);
            assert_eq!(avk_asr_finish(null), FAILED);
            assert!(avk_asr_next(null).is_null());
            assert_eq!(avk_asr_failed(null), 1);
            avk_asr_close(null);
        }
    }

    #[test]
    fn a_model_that_is_not_there_says_why() {
        let mut reason = [0 as c_char; 64];
        let asr = unsafe { avk_asr_open(c"/nowhere".as_ptr(), c"/nowhere".as_ptr(), c"nl".as_ptr(), reason.as_mut_ptr(), 64) };
        assert!(asr.is_null());
        assert!(!unsafe { CStr::from_ptr(reason.as_ptr()) }.is_empty());
    }

    #[test]
    fn a_failed_transcription_stays_failed_and_can_be_closed() {
        let asr = Box::into_raw(Box::new(empty(true)));
        unsafe {
            assert_eq!(avk_asr_push(asr, [0.0].as_ptr(), 1), FAILED);
            assert_eq!(avk_asr_finish(asr), FAILED);
            assert!(avk_asr_next(asr).is_null());
            assert_eq!(avk_asr_failed(asr), 1);
            avk_asr_close(asr);
        }
    }

    #[test]
    fn words_are_one_to_a_line_with_nothing_to_split_them() {
        let words = [
            Word { text: "een\ttab\n".into(), start: 0.5, end: 1.0, join: false },
            Word { text: "!".into(), start: 1.0, end: 1.25, join: true },
        ];
        assert_eq!(lines(&words).to_str().unwrap(), "0.50\t1.00\t0\teen tab \n1.00\t1.25\t1\t!\n");
    }
}
