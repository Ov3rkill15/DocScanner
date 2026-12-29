//! Reads the motion sensor through the NDK, to know which way the phone is held.

use std::ptr::null_mut;

use ndk_sys::*;

use super::tilt::quarter_turns;

const SAMPLE_US: i32 = 100_000;

/// Must stay on the thread that created it, because the sensor queue belongs to its looper.
pub struct Gravity {
    manager: *mut ASensorManager,
    sensor: *const ASensor,
    queue: *mut ASensorEventQueue,
    turns: i32,
}

impl Gravity {
    /// None on a phone without the sensor; photos then keep the portrait direction.
    pub fn new() -> Option<Self> {
        unsafe {
            // The package-aware replacement needs Android 8 and the app's name.
            let manager = ASensorManager_getInstance();
            if manager.is_null() {
                return None;
            }
            let sensor =
                ASensorManager_getDefaultSensor(manager, ASENSOR_TYPE_ACCELEROMETER as i32);
            if sensor.is_null() {
                return None;
            }
            let looper = ALooper_prepare(ALOOPER_PREPARE_ALLOW_NON_CALLBACKS as i32);
            let queue = ASensorManager_createEventQueue(manager, looper, 1, None, null_mut());
            if queue.is_null() {
                return None;
            }
            let gravity = Self {
                manager,
                sensor,
                queue,
                turns: 0,
            };
            if ASensorEventQueue_enableSensor(queue, sensor) != 0 {
                return None;
            }
            ASensorEventQueue_setEventRate(queue, sensor, SAMPLE_US);
            Some(gravity)
        }
    }

    /// Quarter turns clockwise that make a photo taken now upright. Never waits.
    pub fn quarter_turns(&mut self) -> i32 {
        unsafe {
            let mut events: [ASensorEvent; 8] = std::mem::zeroed();
            loop {
                let count = ASensorEventQueue_getEvents(self.queue, events.as_mut_ptr(), 8);
                if count <= 0 {
                    return self.turns;
                }
                for event in &events[..count as usize] {
                    // Every sensor event starts with plain floats, whatever the sensor.
                    let values = std::ptr::addr_of!(event.__bindgen_anon_1).cast::<[f32; 2]>();
                    let [x, y] = values.read_unaligned();
                    self.turns = quarter_turns(self.turns, x, y);
                }
            }
        }
    }
}

impl Drop for Gravity {
    fn drop(&mut self) {
        unsafe {
            ASensorEventQueue_disableSensor(self.queue, self.sensor);
            ASensorManager_destroyEventQueue(self.manager, self.queue);
        }
    }
}
