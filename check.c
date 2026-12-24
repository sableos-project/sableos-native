typedef unsigned char u8; typedef unsigned short u16; typedef long L;
struct msg { u16 addr, flags, len; u8 *buf; };
struct rdwr { struct msg *m; unsigned n; };
static L sc(L n, L a, L b, L c, L d) {
  register L x8 asm("x8") = n, x0 asm("x0") = a, x1 asm("x1") = b, x2 asm("x2") = c, x3 asm("x3") = d;
  asm volatile("svc 0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3) : "memory", "cc");
  return x0;
}
static int fd; static char o[256]; static int n;
static void ch(int c) { o[n++] = c; }
static void flush(void) { ch('\n'); sc(64, 1, (L)o, n, 0); n = 0; }
static void ms(L t) { L ts[2] = {0, t * 1000000}; sc(101, (L)ts, 0, 0, 0); }
static int rd(u8 r, u8 *b, int len) {
  struct msg m[2] = {{0x30, 0, 1, &r}, {0x30, 1, len, b}}; struct rdwr x = {m, 2};
  return sc(29, fd, 0x0707, (L)&x, 0) < 0;
}
static int wr(u8 r, u8 v) {
  u8 b[2] = {r, v}; struct msg m = {0x30, 0, 2, b}; struct rdwr x = {&m, 1};
  return sc(29, fd, 0x0707, (L)&x, 0) < 0;
}
static void hex(u8 v) { ch("0123456789abcdef"[v >> 4]); ch("0123456789abcdef"[v & 15]); }
static void num(int v) { char t[12]; int i = 0; ch(' '); if (v < 0) { ch('-'); v = -v; } do t[i++] = '0' + v % 10; while (v /= 10); while (i) ch(t[--i]); }
static void dump(void) { for (int r = 0; r < 0x40; r++) { u8 v = 0xee; rd(r, &v, 1); hex(v); if ((r & 7) == 7) ch(' '); } flush(); }
static void one(u8 pulse) {
  u8 b[9], s; wr(0x1b, pulse); ms(2); wr(0x1b, 1);
  for (int i = 0; i < 30; i++) { ms(2); if (!rd(0x18, &s, 1) && (s & 0x40)) break; }
  rd(0, b, 9);
  for (int i = 0; i < 3; i++) num(((b[2 * i] << 12) | (b[2 * i + 1] << 4) | (b[6 + i] >> 4)) - 524288);
  ch(' '); ch('|');
}
void _start(void) {
  fd = sc(56, -100, (L)"/dev/i2c-1", 2, 0);
  if (fd < 0) { ch('E'); num(fd); flush(); sc(93, 1, 0, 0, 0); }
  dump(); num(wr(0x1c, 0x80)); flush(); ms(30); dump();
  for (int i = 0; i < 60; i++) { one(8); one(16); flush(); ms(200); }
  dump(); sc(93, 0, 0, 0, 0);
}
