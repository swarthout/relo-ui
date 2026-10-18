//! Native frame-sampling ABI over the canonical shared motion implementation.
use relo_core::motion;
use std::ffi::{CStr, CString, c_char};

/// # Safety
/// `output` points to four writable u32 words (state, actions, eligible, animated).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn relo_motion_transition(
    state: u32,
    features: u32,
    mask: u32,
    output: *mut u32,
) {
    if !output.is_null() {
        unsafe { std::slice::from_raw_parts_mut(output, 4) }
            .copy_from_slice(&motion::lifecycle::transition(state, features, mask).words());
    }
}

/// # Safety
/// `row` points to 32 writable doubles.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn relo_motion_retarget(row: *mut f64, target: f64, now: f64, animated: u32) {
    if !row.is_null() {
        motion::retarget(
            unsafe { std::slice::from_raw_parts_mut(row, motion::STRIDE) },
            target,
            now,
            animated != 0,
        );
    }
}
/// # Safety
/// `row` points to 32 writable doubles, sampled at `now` before this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn relo_motion_rebase(row: *mut f64, delta: f64, now: f64, animated: u32) {
    if !row.is_null() {
        motion::rebase(
            unsafe { std::slice::from_raw_parts_mut(row, motion::STRIDE) },
            delta,
            now,
            animated != 0,
        )
    }
}
/// # Safety
/// `rgba` points to four writable doubles in sRGB, alpha last.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn relo_motion_color(rgba: *mut f64) {
    if rgba.is_null() {
        return;
    }
    let values = unsafe { std::slice::from_raw_parts_mut(rgba, 4) };
    let linear = motion::linear_color([values[0], values[1], values[2], values[3]]);
    values.copy_from_slice(&linear);
}

fn compile(source: &str, states: u32, reduced: bool) -> String {
    match motion::compile(source, states, reduced) {
        Ok(plan) => serde_json::to_string(&plan).unwrap(),
        Err(message) => serde_json::json!({"error":message}).to_string(),
    }
}

/// # Safety
/// `source` must point to a null-terminated UTF-8 string valid for this call.
/// The returned allocation must be freed once with relo_motion_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn relo_motion_compile(
    source: *const c_char,
    states: u32,
    reduced: u32,
) -> *mut c_char {
    if source.is_null() {
        return std::ptr::null_mut();
    }
    let source = unsafe { CStr::from_ptr(source) }.to_str().unwrap_or("");
    CString::new(compile(source, states, reduced != 0))
        .unwrap()
        .into_raw()
}
/// # Safety
/// `value` is null or a live allocation returned by relo_motion_compile.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn relo_motion_free(value: *mut c_char) {
    if !value.is_null() {
        drop(unsafe { CString::from_raw(value) });
    }
}
/// # Safety
/// `rows` must be aligned, writable, and contain `count * 32` doubles.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn relo_motion_sample(rows: *mut f64, count: u32, now: f64) -> u32 {
    if rows.is_null() || count as usize > motion::CAPACITY {
        return 0;
    }
    motion::sample(
        unsafe { std::slice::from_raw_parts_mut(rows, count as usize * motion::STRIDE) },
        now,
    ) as u32
}

#[cfg(feature = "jni")]
mod android {
    use super::*;
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_relo_1ui_core_MotionNative_transition(
        env: JNIEnv,
        _: JClass,
        state: jint,
        features: jint,
        mask: jint,
    ) -> jni::sys::jintArray {
        let words =
            motion::lifecycle::transition(state as u32, features as u32, mask as u32).words();
        let Ok(array) = env.new_int_array(4) else {
            return std::ptr::null_mut();
        };
        if env
            .set_int_array_region(&array, 0, &words.map(|word| word as jint))
            .is_err()
        {
            return std::ptr::null_mut();
        }
        array.into_raw()
    }
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_relo_1ui_core_MotionNative_retarget(
        env: JNIEnv,
        _: JClass,
        rows: JByteBuffer,
        index: jint,
        target: jdouble,
        now: jdouble,
        animated: jint,
    ) {
        let Ok(bytes) = env.get_direct_buffer_capacity(&rows) else {
            return;
        };
        let Ok(ptr) = env.get_direct_buffer_address(&rows) else {
            return;
        };
        if !(ptr as usize).is_multiple_of(8)
            || index < 0
            || (index as usize + 1) * motion::STRIDE * 8 > bytes
        {
            return;
        }
        unsafe {
            relo_motion_retarget(
                ptr.cast::<f64>().add(index as usize * motion::STRIDE),
                target,
                now,
                animated as u32,
            );
        }
    }
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_relo_1ui_core_MotionNative_rebase(
        env: JNIEnv,
        _: JClass,
        rows: JByteBuffer,
        index: jint,
        delta: jdouble,
        now: jdouble,
        animated: jint,
    ) {
        let Ok(bytes) = env.get_direct_buffer_capacity(&rows) else {
            return;
        };
        let Ok(ptr) = env.get_direct_buffer_address(&rows) else {
            return;
        };
        if index < 0
            || !(ptr as usize).is_multiple_of(8)
            || (index as usize + 1) * motion::STRIDE * 8 > bytes
        {
            return;
        }
        unsafe {
            relo_motion_rebase(
                ptr.cast::<f64>().add(index as usize * motion::STRIDE),
                delta,
                now,
                animated as u32,
            )
        }
    }
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_relo_1ui_core_MotionNative_color(
        env: JNIEnv,
        _: JClass,
        rows: JByteBuffer,
    ) {
        let Ok(bytes) = env.get_direct_buffer_capacity(&rows) else {
            return;
        };
        let Ok(ptr) = env.get_direct_buffer_address(&rows) else {
            return;
        };
        if bytes >= 32 && (ptr as usize).is_multiple_of(8) {
            unsafe {
                relo_motion_color(ptr.cast());
            }
        }
    }
    use jni::{
        JNIEnv,
        objects::{JByteBuffer, JClass, JString},
        sys::{jdouble, jint, jstring},
    };
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_relo_1ui_core_MotionNative_compile(
        mut env: JNIEnv,
        _: JClass,
        source: JString,
        states: jint,
        reduced: jint,
    ) -> jstring {
        let result = env
            .get_string(&source)
            .map(|source| compile(source.to_str().unwrap_or(""), states as u32, reduced != 0));
        result
            .ok()
            .and_then(|s| env.new_string(s).ok())
            .map_or(std::ptr::null_mut(), |s| s.into_raw())
    }
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_relo_1ui_core_MotionNative_sample(
        env: JNIEnv,
        _: JClass,
        rows: JByteBuffer,
        count: jint,
        now: jdouble,
    ) -> jint {
        if count < 0 || count as usize > motion::CAPACITY {
            return 0;
        }
        let Ok(bytes) = env.get_direct_buffer_capacity(&rows) else {
            return 0;
        };
        let Ok(ptr) = env.get_direct_buffer_address(&rows) else {
            return 0;
        };
        if bytes < count as usize * motion::STRIDE * 8 || !(ptr as usize).is_multiple_of(8) {
            return 0;
        }
        unsafe { relo_motion_sample(ptr.cast(), count as u32, now) as jint }
    }
}
