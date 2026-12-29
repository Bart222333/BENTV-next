// Swift 桥接层公开声明（umbrella 经此暴露 cj_* 给 Swift）。
#ifndef BTvod_CQuickJS_shim_h
#define BTvod_CQuickJS_shim_h

#include "quickjs.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

bool cj_is_exception(JSValue v);
bool cj_is_object(JSValue v);
bool cj_is_string(JSValue v);
bool cj_is_undefined(JSValue v);
bool cj_is_true(JSContext *ctx, JSValue v);
JSValue cj_undefined(void);

const char *cj_to_c_string(JSContext *ctx, JSValue v);
void cj_free_c_string(JSContext *ctx, const char *s);

JSValue cj_new_int32(JSContext *ctx, int32_t v);
JSValue cj_new_object(JSContext *ctx);
JSValue cj_new_string(JSContext *ctx, const char *s);
JSValue cj_json_stringify(JSContext *ctx, JSValue v);

int cj_set_property_str(JSContext *ctx, JSValue obj, const char *prop, JSValue v);
JSValue cj_get_property_str(JSContext *ctx, JSValue obj, const char *prop);
int cj_object_key_count(JSContext *ctx, JSValue obj);
const char *cj_object_key_at(JSContext *ctx, JSValue obj, int index);
JSValue cj_object_value_at(JSContext *ctx, JSValue obj, int index);

JSValue cj_eval(JSContext *ctx, const char *buf, size_t len, const char *filename);
JSValue cj_call(JSContext *ctx, JSValue func, JSValue thisv, int argc, JSValue *argv);
JSValue cj_get_global(JSContext *ctx);
JSValue cj_new_c_function_data(JSContext *ctx, JSCFunctionData *func, int length,
                               int magic, int data_len, JSValue *data);
int cj_pump_jobs(JSRuntime *rt, JSContext *ctx);
JSValue cj_get_exception(JSContext *ctx);
void cj_free_value(JSContext *ctx, JSValue v);

typedef JSValue (*CJImplFunc)(JSContext *, JSValue, int, JSValue *, int, JSValue *);
void cj_set_req_impl(CJImplFunc f);
void cj_set_console_impl(CJImplFunc f);
void cj_set_req_impl_bits(uint64_t bits);
void cj_set_console_impl_bits(uint64_t bits);
JSValue cj_req_tramp(JSContext *ctx, JSValue this_val, int argc, JSValue *argv,
                     int magic, JSValue *func_data);
JSValue cj_console_tramp(JSContext *ctx, JSValue this_val, int argc, JSValue *argv,
                         int magic, JSValue *func_data);

JSRuntime *cj_new_runtime(void);
void cj_set_memory_limit(JSRuntime *rt, size_t limit);
JSContext *cj_new_context(JSRuntime *rt);
void cj_free_context(JSContext *ctx);
void cj_free_runtime(JSRuntime *rt);

#endif
