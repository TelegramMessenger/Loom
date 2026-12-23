#include "loom_trace.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int in_fd = -1, out_fd = -1;
static int captured[2] = {-1, -1};
static off_t captured_at[2];
static loom_trace_dispatch dispatcher;
static int real_stderr = 2;

static uint8_t *out_buf;
static size_t out_len, out_cap;
static uint8_t *in_buf;
static size_t in_len, in_cap, in_pos;

static void fail(const char *what) {
    dprintf(real_stderr, "LoomTraceNative: %s\n", what);
    _exit(70);
}

static void write_all(int fd, const void *data, size_t length) {
    const uint8_t *p = data;
    while (length > 0) {
        ssize_t n = write(fd, p, length);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) _exit(0);
        p += n;
        length -= (size_t)n;
    }
}

static void read_all(void *data, size_t length) {
    uint8_t *p = data;
    while (length > 0) {
        ssize_t n = read(in_fd, p, length);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) _exit(0);
        p += n;
        length -= (size_t)n;
    }
}

static void reserve(size_t more) {
    if (out_len + more <= out_cap) return;
    while (out_len + more > out_cap) out_cap = out_cap ? out_cap * 2 : 4096;
    out_buf = realloc(out_buf, out_cap);
    if (!out_buf) fail("out of memory");
}

static void begin(uint8_t kind) {
    out_len = 0;
    reserve(5);
    out_len = 4;
    out_buf[out_len++] = kind;
}

static void forward_output(void) {
    fflush(stdout);
    fflush(stderr);
    for (int s = 0; s < 2; s++) {
        if (captured[s] < 0) continue;
        uint8_t chunk[65536];
        for (;;) {
            ssize_t n = pread(captured[s], chunk + 6, sizeof chunk - 6, captured_at[s]);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) break;
            captured_at[s] += n;
            uint32_t length = (uint32_t)n + 2;
            memcpy(chunk, &length, 4);
            chunk[4] = 'O';
            chunk[5] = (uint8_t)(s + 1);
            write_all(out_fd, chunk, (size_t)n + 6);
        }
    }
}

static void send_message(void) {
    forward_output();
    uint32_t length = (uint32_t)(out_len - 4);
    memcpy(out_buf, &length, 4);
    write_all(out_fd, out_buf, out_len);
}

static uint8_t receive(void) {
    uint32_t length;
    read_all(&length, 4);
    if (length > in_cap) {
        in_cap = length;
        in_buf = realloc(in_buf, in_cap);
        if (!in_buf) fail("out of memory");
    }
    read_all(in_buf, length);
    in_len = length;
    in_pos = 1;
    return length > 0 ? in_buf[0] : 0;
}

static void take(void *data, size_t length) {
    if (in_pos + length > in_len) fail("short reply");
    if (data && length) memcpy(data, in_buf + in_pos, length);
    in_pos += length;
}

void lt_call(uint32_t index) {
    begin('C');
    lt_put_u32(index);
}

void lt_put_bytes(const void *data, size_t length) {
    reserve(length);
    if (length) memcpy(out_buf + out_len, data, length);
    out_len += length;
}

void lt_put_bool(bool v) { uint8_t b = v ? 1 : 0; lt_put_bytes(&b, 1); }
void lt_put_u8(uint8_t v) { lt_put_bytes(&v, 1); }
void lt_put_i32(int32_t v) { lt_put_bytes(&v, 4); }
void lt_put_u32(uint32_t v) { lt_put_bytes(&v, 4); }
void lt_put_f32(float v) { lt_put_bytes(&v, 4); }
void lt_put_f64(double v) { lt_put_bytes(&v, 8); }
void lt_put_u64(uint64_t v) { lt_put_bytes(&v, 8); }
void lt_put_i64(int64_t v) { lt_put_bytes(&v, 8); }

void lt_put_string(const char *s) {
    uint32_t length = (uint32_t)strlen(s);
    lt_put_u32(length);
    lt_put_bytes(s, length);
}

static void run_entry(void) {
    uint32_t length, count;
    take(&length, 4);
    char name[128];
    if (length >= sizeof name) fail("entry point name too long");
    take(name, length);
    name[length] = 0;
    take(&count, 4);
    double args[32];
    if (count > 32) fail("too many arguments");
    take(args, count * sizeof(double));
    int32_t has = 0;
    double value = dispatcher(name, args, count, &has);
    begin('X');
    lt_put_u8(has ? 1 : 0);
    lt_put_f64(value);
    send_message();
}

void lt_wait(void) {
    send_message();
    for (;;) {
        uint8_t kind = receive();
        if (kind == 'R') return;
        if (kind == 'E') { run_entry(); continue; }
        fail("unexpected message while waiting for a reply");
    }
}

bool lt_get_bool(void) { uint8_t b; take(&b, 1); return b != 0; }
uint8_t lt_get_u8(void) { uint8_t v; take(&v, 1); return v; }
int32_t lt_get_i32(void) { int32_t v; take(&v, 4); return v; }
uint32_t lt_get_u32(void) { uint32_t v; take(&v, 4); return v; }
float lt_get_f32(void) { float v; take(&v, 4); return v; }
double lt_get_f64(void) { double v; take(&v, 8); return v; }
uint64_t lt_get_u64(void) { uint64_t v; take(&v, 8); return v; }
int64_t lt_get_i64(void) { int64_t v; take(&v, 8); return v; }
void lt_get_bytes(void *data, size_t length) { take(data, length); }
void lt_done(void) {}

static int capture(int fd) {
    const char *dir = getenv("TMPDIR");
    char path[1024];
    snprintf(path, sizeof path, "%s/loom-trace-XXXXXX", dir && *dir ? dir : "/tmp");
    int file = mkstemp(path);
    if (file < 0) fail("cannot create an output file");
    unlink(path);
    if (dup2(file, fd) < 0) fail("cannot redirect output");
    return file;
}

int32_t loom_trace_serve(loom_trace_dispatch dispatch) {
    dispatcher = dispatch;
    const char *in = getenv("LOOM_TRACE_IN"), *out = getenv("LOOM_TRACE_OUT");
    if (!in || !out) fail("run me through test/trace.mjs native (LOOM_TRACE_IN and LOOM_TRACE_OUT are not set)");
    in_fd = open(in, O_RDONLY);
    out_fd = open(out, O_WRONLY);
    if (in_fd < 0 || out_fd < 0) fail("cannot open the trace fifos");
    real_stderr = dup(2);
    setvbuf(stdout, NULL, _IONBF, 0);
    setvbuf(stderr, NULL, _IONBF, 0);
    captured[0] = capture(1);
    captured[1] = capture(2);
    begin('H');
    lt_put_string(loom_trace_header_hash);
    send_message();
    for (;;) {
        uint8_t kind = receive();
        if (kind != 'E') fail("expected an entry point call");
        run_entry();
    }
}
