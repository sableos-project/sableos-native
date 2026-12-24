#pragma once

#include <cstddef>
#include <cstdint>

// The games themselves are in core/, in Rust; core/src/lib.rs says what each
// call does.
struct SgSession;
struct SgBytes {
    uint8_t *data;
    size_t   len;
};

extern "C" {
void       sg_free(SgBytes bytes);
void       sg_open(const char *folder);
SgBytes    sg_catalog();
SgBytes    sg_icon(const char *id);
SgSession *sg_new(const char *id, uint32_t option);
void       sg_end(SgSession *s);
void       sg_keep(SgSession *s);
void       sg_resize(SgSession *s, float w, float h);
bool       sg_key(SgSession *s, uint32_t code, bool down, bool again);
void       sg_touch(SgSession *s, uint32_t phase, float x, float y);
void       sg_tilt(SgSession *s, float x, float y);
bool       sg_live(const SgSession *s);
void       sg_tick(SgSession *s, float seconds);
SgBytes    sg_draw(const SgSession *s);
uint32_t   sg_asks(SgSession *s);
float      sg_buzz(SgSession *s);
void       sg_restart(SgSession *s);
bool       sg_back(SgSession *s);
void       sg_option(SgSession *s, uint32_t value);
SgBytes    sg_extras(const SgSession *s);
void       sg_act(SgSession *s, uint32_t id);
}
