use relo_core::motion::{self, STRIDE};
use std::{
    alloc::{GlobalAlloc, Layout, System},
    sync::atomic::{AtomicUsize, Ordering},
    time::Instant,
};
struct CountingAllocator;
static ALLOCATIONS: AtomicUsize = AtomicUsize::new(0);
unsafe impl GlobalAlloc for CountingAllocator {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        ALLOCATIONS.fetch_add(1, Ordering::Relaxed);
        unsafe { System.alloc(layout) }
    }
    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        unsafe { System.dealloc(ptr, layout) }
    }
}
#[global_allocator]
static ALLOCATOR: CountingAllocator = CountingAllocator;
fn scene(count: usize, colors: bool) -> serde_json::Value {
    let settings = motion::compile("spring", 0, false).unwrap().settings;
    let mut rows = vec![0.; count * STRIDE];
    for r in rows.as_chunks_mut::<STRIDE>().0 {
        r[6] = settings.mass;
        r[7] = settings.stiffness;
        r[8] = settings.damping;
        r[13] = 0.001;
        r[14] = 0.01;
        r[15] = 0.;
        r[16] = 100.;
    }
    if colors {
        for i in (0..count - 3).step_by(4) {
            rows[i * STRIDE + 18] = 1.;
            for j in i..i + 4 {
                rows[j * STRIDE + 16] = 1.;
            }
        }
    }
    let mut times = vec![0.; 3600];
    let allocations = ALLOCATIONS.load(Ordering::Relaxed);
    for (frame, elapsed) in times.iter_mut().enumerate() {
        let now = frame as f64 / 120.;
        if frame % 24 == 0 {
            let target = if frame % 48 == 0 {
                if colors { 0.9 } else { 100. }
            } else {
                if colors { 0.1 } else { 0. }
            };
            for r in rows.as_chunks_mut::<STRIDE>().0 {
                motion::retarget(r, target, now, true);
            }
        }
        let start = Instant::now();
        motion::sample(&mut rows, now);
        *elapsed = start.elapsed().as_secs_f64() * 1000.;
    }
    let allocations = ALLOCATIONS.load(Ordering::Relaxed) - allocations;
    times.sort_by(f64::total_cmp);
    assert_eq!(
        allocations, 0,
        "sampling and retargeting must allocate nothing"
    );
    serde_json::json!({"channels":count,"colorProjection":colors,"frames":3600,"hz":120,"allocations":allocations,"medianMs":times[1800],"p95Ms":times[3420],"maxMs":times[3599]})
}
fn main() {
    let result = serde_json::json!({"scope":"release Rust solver only; native paint and device frame pacing require device profiling","scenes":[scene(240,false),scene(840,true),scene(1024,false)]});
    println!("{}", serde_json::to_string_pretty(&result).unwrap());
}
