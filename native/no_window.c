// Where Kiln was built without GTK, saying so is all there is to do. Every other command works without a window.
#if !defined(__linux__) || !__has_include(<adwaita.h>)
#include <stddef.h>
#include <stdint.h>
#include <string.h>

int32_t kiln_window_open(const uint8_t *name, size_t n, uint32_t w, uint32_t h, uint32_t quiet, uint8_t *err, size_t cap) {
    static const char why[] = "this Kiln was built without a window; `kiln render` makes the same pictures";
    (void)name, (void)n, (void)w, (void)h, (void)quiet;
    if (cap) memset(err, 0, cap), memcpy(err, why, sizeof why < cap ? sizeof why : cap);
    return -1;
}
void kiln_window_run(void) {}
void kiln_window_close(void) {}
int32_t kiln_window_next(void *out, size_t n, uint32_t ms) { (void)out, (void)n, (void)ms; return 0; }
int32_t kiln_window_show(const uint8_t *rgba, size_t len, uint32_t w, uint32_t h, uint32_t fade) { (void)rgba, (void)len, (void)w, (void)h, (void)fade; return 0; }
void kiln_window_progress(float done) { (void)done; }
void kiln_window_away(uint32_t yes) { (void)yes; }
void kiln_window_clock(double time, double duration, uint32_t playing) { (void)time, (void)duration, (void)playing; }
void kiln_window_say(const uint8_t *title, size_t a, const uint8_t *words, size_t b) { (void)title, (void)a, (void)words, (void)b; }
void kiln_window_view(uint32_t which) { (void)which; }
void kiln_window_copy(const uint8_t *s, size_t n) { (void)s, (void)n; }
int32_t kiln_window_shot(const uint8_t *path, size_t n, uint8_t *err, size_t cap) { (void)path, (void)n, (void)err, (void)cap; return -1; }
void kiln_window_note(const uint8_t *s, size_t n) { (void)s, (void)n; }
void kiln_window_outline(const uint8_t *far, size_t n, uint32_t w, uint32_t h, float x, float y, float wide, float tall) { (void)far, (void)n, (void)w, (void)h, (void)x, (void)y, (void)wide, (void)tall; }
void kiln_window_knobs(const float *places, size_t n) { (void)places, (void)n; }
void kiln_window_card(const uint8_t *json, size_t n, float x, float y, float wide, float tall) { (void)json, (void)n, (void)x, (void)y, (void)wide, (void)tall; }
void kiln_window_ball(uint32_t id, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) { (void)id, (void)rgba, (void)n, (void)w, (void)h; }
void kiln_window_steps(const uint8_t *undo, size_t a, const uint8_t *redo, size_t b) { (void)undo, (void)a, (void)redo, (void)b; }
int32_t kiln_window_words(uint8_t *out, size_t n) { (void)out, (void)n; return 0; }
void kiln_window_denoiser(uint32_t state) { (void)state; }
void kiln_window_furnish(void) {}
void kiln_window_scenes(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_retitle(const uint8_t *s, size_t n) { (void)s, (void)n; }
void kiln_window_keep(const uint8_t *path, size_t n) { (void)path, (void)n; }
void kiln_window_talk(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_live(const uint8_t *who, size_t n, const uint8_t *text, size_t m) { (void)who, (void)n, (void)text, (void)m; }
void kiln_window_jobs(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_computers(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_frame(const uint8_t *job, size_t n, const uint8_t *png, size_t len) { (void)job, (void)n, (void)png, (void)len; }
void kiln_window_details(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_sights(const float *places, size_t n) { (void)places, (void)n; }
void kiln_window_six(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_tile(uint32_t which, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) { (void)which, (void)rgba, (void)n, (void)w, (void)h; }
void kiln_window_course(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_still(uint32_t which, uint32_t many, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) { (void)which, (void)many, (void)rgba, (void)n, (void)w, (void)h; }
void kiln_window_lanes(const uint8_t *json, size_t n, const uint8_t *shapes, size_t m) { (void)json, (void)n, (void)shapes, (void)m; }
void kiln_window_shots(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_way(const float *places, size_t n, int32_t picked) { (void)places, (void)n, (void)picked; }
void kiln_window_dots(const float *spots, size_t n, const float *lines, size_t m) { (void)spots, (void)n, (void)lines, (void)m; }
void kiln_window_ink(const float *places, size_t n, float r, float g, float b, float wide, uint32_t how) { (void)places, (void)n, (void)r, (void)g, (void)b, (void)wide, (void)how; }
void kiln_window_pencil(uint32_t yes) { (void)yes; }
void kiln_window_asks(const uint8_t *json, size_t n) { (void)json, (void)n; }
void kiln_window_ask_spots(const float *places, size_t n) { (void)places, (void)n; }
void kiln_window_compare(const uint8_t *json, size_t n) { (void)json, (void)n; }
int32_t kiln_window_before(const uint8_t *rgba, size_t len, uint32_t w, uint32_t h, uint32_t fade) { (void)rgba, (void)len, (void)w, (void)h, (void)fade; return 0; }
void kiln_window_ways(uint32_t flat, uint32_t opened) { (void)flat, (void)opened; }
void kiln_window_sun(const uint8_t *json, size_t n, const float *places, size_t count) { (void)json, (void)n, (void)places, (void)count; }
void kiln_window_rouse(const uint8_t *program, size_t n, const uint8_t *memory, size_t m) { (void)program, (void)n, (void)memory, (void)m; }
#endif
