use std::ffi::{CStr, CString};
use std::os::raw::c_char;

use serde::Serialize;

use crate::engine::PaperTradingEngine;
use crate::models::{GridCreateRequest, OrderRequest, PositionDirection};

#[derive(Serialize)]
struct FfiResponse<T: Serialize> {
    ok: bool,
    data: Option<T>,
    error: Option<String>,
}

fn to_c_json<T: Serialize>(result: Result<T, String>) -> *mut c_char {
    let payload = match result {
        Ok(data) => FfiResponse {
            ok: true,
            data: Some(data),
            error: None,
        },
        Err(err) => FfiResponse {
            ok: false,
            data: None,
            error: Some(err),
        },
    };
    let json = serde_json::to_string(&payload)
        .unwrap_or_else(|e| format!(r#"{{"ok":false,"error":"serialize error: {}"}}"#, e));
    CString::new(json)
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"nul byte"}"#).unwrap())
        .into_raw()
}

unsafe fn parse_c_str(ptr: *const c_char) -> Result<String, String> {
    if ptr.is_null() {
        return Err("null pointer".to_string());
    }
    CStr::from_ptr(ptr)
        .to_str()
        .map(|s| s.to_string())
        .map_err(|e| format!("invalid utf-8: {}", e))
}

#[no_mangle]
pub extern "C" fn engine_create(initial_balance: f64, seed: u64) -> *mut PaperTradingEngine {
    let engine = PaperTradingEngine::new(initial_balance, seed);
    Box::into_raw(Box::new(engine))
}

#[no_mangle]
pub unsafe extern "C" fn engine_destroy(engine: *mut PaperTradingEngine) {
    if !engine.is_null() {
        drop(Box::from_raw(engine));
    }
}

#[no_mangle]
pub unsafe extern "C" fn engine_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

#[no_mangle]
pub unsafe extern "C" fn engine_get_snapshot(engine: *mut PaperTradingEngine) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &*engine;
    to_c_json(Ok(eng.snapshot()))
}

#[no_mangle]
pub unsafe extern "C" fn engine_step_tick(engine: *mut PaperTradingEngine) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &mut *engine;
    to_c_json(Ok(eng.step_tick()))
}

#[no_mangle]
pub unsafe extern "C" fn engine_place_order(
    engine: *mut PaperTradingEngine,
    order_json: *const c_char,
) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &mut *engine;
    let res = parse_c_str(order_json)
        .and_then(|s| serde_json::from_str::<OrderRequest>(&s).map_err(|e| e.to_string()))
        .and_then(|req| eng.place_order(req));
    to_c_json(res)
}

#[no_mangle]
pub unsafe extern "C" fn engine_cancel_order(
    engine: *mut PaperTradingEngine,
    order_id: *const c_char,
) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &mut *engine;
    let res = parse_c_str(order_id).and_then(|id| eng.cancel_order(&id));
    to_c_json(res)
}

#[no_mangle]
pub unsafe extern "C" fn engine_reverse_position(
    engine: *mut PaperTradingEngine,
    symbol: *const c_char,
    is_long: bool,
) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &mut *engine;
    let dir = if is_long {
        PositionDirection::Long
    } else {
        PositionDirection::Short
    };
    let res = parse_c_str(symbol).and_then(|sym| eng.reverse_position(&sym, dir));
    to_c_json(res)
}

#[no_mangle]
pub unsafe extern "C" fn engine_close_all(
    engine: *mut PaperTradingEngine,
    symbol_or_empty: *const c_char,
) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &mut *engine;
    let filter = parse_c_str(symbol_or_empty).unwrap_or_default();
    let opt = if filter.is_empty() {
        None
    } else {
        Some(filter.as_str())
    };
    to_c_json(Ok(eng.close_all_positions(opt)))
}

#[no_mangle]
pub unsafe extern "C" fn engine_create_grid(
    engine: *mut PaperTradingEngine,
    grid_json: *const c_char,
) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &mut *engine;
    let res = parse_c_str(grid_json)
        .and_then(|s| serde_json::from_str::<GridCreateRequest>(&s).map_err(|e| e.to_string()))
        .and_then(|req| eng.create_grid(req));
    to_c_json(res)
}

#[no_mangle]
pub unsafe extern "C" fn engine_toggle_grid(
    engine: *mut PaperTradingEngine,
    grid_id: *const c_char,
) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &mut *engine;
    let res = parse_c_str(grid_id).and_then(|id| eng.toggle_grid(&id));
    to_c_json(res)
}

#[no_mangle]
pub unsafe extern "C" fn engine_delete_grid(
    engine: *mut PaperTradingEngine,
    grid_id: *const c_char,
) -> *mut c_char {
    if engine.is_null() {
        return to_c_json::<()>(Err("engine is null".to_string()));
    }
    let eng = &mut *engine;
    let res = parse_c_str(grid_id).and_then(|id| eng.delete_grid(&id));
    to_c_json(res)
}
