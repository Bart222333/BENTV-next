// Swift 桥接层：quickjs.h 的宏与 static inline 函数不会导入 Swift，统一在此包一层。
// 引擎来源：quickjs-ng v0.17.0（MIT），API 以本目录 quickjs.h 实际签名为准。
#include "quickjs.h"
#include "shim.h"
#include <stdlib.h>

bool cj_is_exception(JSValue v) { return JS_IsException(v); }
bool cj_is_object(JSValue v) { return JS_IsObject(v); }
bool cj_is_string(JSValue v) { return JS_IsString(v); }
bool cj_is_undefined(JSValue v) { return JS_IsUndefined(v); }
bool cj_is_true(JSContext *ctx, JSValue v) { return JS_ToBool(ctx, v) == 1; }

JSValue cj_undefined(void) { return JS_UNDEFINED; }

const char *cj_to_c_string(JSContext *ctx, JSValue v) { return JS_ToCString(ctx, v); }
void cj_free_c_string(JSContext *ctx, const char *s) { JS_FreeCString(ctx, s); }

JSValue cj_new_int32(JSContext *ctx, int32_t v) { return JS_NewInt32(ctx, v); }
JSValue cj_new_object(JSContext *ctx) { return JS_NewObject(ctx); }
JSValue cj_new_string(JSContext *ctx, const char *s) { return JS_NewString(ctx, s); }
JSValue cj_json_stringify(JSContext *ctx, JSValue v) {
    return JS_JSONStringify(ctx, v, JS_UNDEFINED, JS_UNDEFINED);
}

int cj_set_property_str(JSContext *ctx, JSValue obj, const char *prop, JSValue v) {
    return JS_SetPropertyStr(ctx, obj, prop, v);
}
JSValue cj_get_property_str(JSContext *ctx, JSValue obj, const char *prop) {
    return JS_GetPropertyStr(ctx, obj, prop);
}

/// 对象自有字符串键数量（-1 = 非对象/失败）
int cj_object_key_count(JSContext *ctx, JSValue obj) {
    JSPropertyEnum *tab = NULL;
    uint32_t len = 0;
    if (JS_GetOwnPropertyNames(ctx, &tab, &len, obj, JS_GPN_STRING_MASK) < 0) {
        return -1;
    }
    JS_FreePropertyEnum(ctx, tab, len);
    return (int)len;
}

/// 第 index 个键名（ctx 管理生命周期，调用方以 cj_free_c_string 释放）
const char *cj_object_key_at(JSContext *ctx, JSValue obj, int index) {
    JSPropertyEnum *tab = NULL;
    uint32_t len = 0;
    if (JS_GetOwnPropertyNames(ctx, &tab, &len, obj, JS_GPN_STRING_MASK) < 0) {
        return NULL;
    }
    if (index < 0 || (uint32_t)index >= len) {
        JS_FreePropertyEnum(ctx, tab, len);
        return NULL;
    }
    const char *name = JS_AtomToCString(ctx, tab[index].atom);
    JS_FreePropertyEnum(ctx, tab, len);
    return name;
}

/// 第 index 个键的值（转移所有权，调用方释放）
JSValue cj_object_value_at(JSContext *ctx, JSValue obj, int index) {
    const char *name = cj_object_key_at(ctx, obj, index);
    if (!name) {
        return JS_UNDEFINED;
    }
    JSValue value = JS_GetPropertyStr(ctx, obj, name);
    JS_FreeCString(ctx, name);
    return value;
}

JSValue cj_eval(JSContext *ctx, const char *buf, size_t len, const char *filename) {
    return JS_Eval(ctx, buf, len, filename, JS_EVAL_TYPE_GLOBAL);
}

JSValue cj_call(JSContext *ctx, JSValue func, JSValue thisv, int argc, JSValue *argv) {
    return JS_Call(ctx, func, thisv, argc, argv);
}
JSValue cj_get_global(JSContext *ctx) { return JS_GetGlobalObject(ctx); }

/// 泵送微任务/待处理作业（async 函数 Promise 结算所需），上限防死循环
int cj_pump_jobs(JSRuntime *rt, JSContext *ctx) {
    JSContext *current = ctx;
    int count = 0;
    while (JS_ExecutePendingJob(rt, &current) > 0) {
        count += 1;
        if (count > 100000) break;
    }
    return count;
}

JSValue cj_new_c_function_data(JSContext *ctx, JSCFunctionData *func, int length,
                               int magic, int data_len, JSValue *data) {
    return JS_NewCFunctionData(ctx, func, length, magic, data_len, data);
}

// Swift 回调注册：C 蹦床转调 Swift 实现函数（绕过 Swift 闭包→C 函数指针的直接转换）
typedef JSValue (*CJImplFunc)(JSContext *, JSValue, int, JSValue *, int, JSValue *);
static CJImplFunc cj_req_impl = NULL;
static CJImplFunc cj_console_impl = NULL;

void cj_set_req_impl(CJImplFunc f) { cj_req_impl = f; }
void cj_set_console_impl(CJImplFunc f) { cj_console_impl = f; }

/// 位模式注册（绕过 Swift 函数→C 函数指针的类型检查崩溃）
void cj_set_req_impl_bits(uint64_t bits) {
    cj_req_impl = (CJImplFunc)(uintptr_t)bits;
}
void cj_set_console_impl_bits(uint64_t bits) {
    cj_console_impl = (CJImplFunc)(uintptr_t)bits;
}

JSValue cj_req_tramp(JSContext *ctx, JSValue this_val, int argc, JSValue *argv,
                     int magic, JSValue *func_data) {
    if (cj_req_impl) {
        return cj_req_impl(ctx, this_val, argc, argv, magic, func_data);
    }
    return cj_undefined();
}

JSValue cj_console_tramp(JSContext *ctx, JSValue this_val, int argc, JSValue *argv,
                         int magic, JSValue *func_data) {
    if (cj_console_impl) {
        return cj_console_impl(ctx, this_val, argc, argv, magic, func_data);
    }
    return cj_undefined();
}

JSValue cj_get_exception(JSContext *ctx) { return JS_GetException(ctx); }
void cj_free_value(JSContext *ctx, JSValue v) { JS_FreeValue(ctx, v); }

JSRuntime *cj_new_runtime(void) { return JS_NewRuntime(); }
void cj_set_memory_limit(JSRuntime *rt, size_t limit) { JS_SetMemoryLimit(rt, limit); }
JSContext *cj_new_context(JSRuntime *rt) { return JS_NewContext(rt); }
void cj_free_context(JSContext *ctx) { JS_FreeContext(ctx); }
void cj_free_runtime(JSRuntime *rt) { JS_FreeRuntime(rt); }
