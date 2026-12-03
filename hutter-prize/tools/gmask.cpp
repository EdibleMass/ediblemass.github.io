// Replays the stream grammar (run_mode.h of the diagnostic source) over a span of the coder stream
// and writes, per stream byte, the mask of bit positions that are coded (bit j set = bit j is free).
// usage: gmask stream.bin dictfile start end out.mask     (dictfile = the run's .dict)
#include "run_mode.h"
#include <vector>
int main(int argc, char** argv) {
  if (argc < 6) { fprintf(stderr, "usage\n"); return 2; }
  FILE* f = fopen(argv[1], "rb"); if (!f) return 2;
  fseek(f, 0, SEEK_END); unsigned long long n = ftell(f);
  unsigned long long lo = strtoull(argv[3], 0, 10), hi = strtoull(argv[4], 0, 10);
  if (hi > n) hi = n;
  FILE* d = fopen(argv[2], "rb"); if (!d) return 2;
  run_mode::gram.Init(d, n, 0);
  if (!run_mode::gram.active()) { fprintf(stderr, "grammar not active\n"); return 2; }
  run_mode::gram.ZoneSperren();
  run_mode::gram.ZoneOeffnen(lo);
  std::vector<unsigned char> buf(hi - lo);
  fseek(f, (long)lo, SEEK_SET);
  if (fread(buf.data(), 1, buf.size(), f) != buf.size()) return 2;
  FILE* o = fopen(argv[5], "wb");
  unsigned long long viol = 0, freeb = 0, firstviol = 0;
  for (unsigned long long i = 0; i < buf.size(); ++i) {
    unsigned c = buf[i], ctx = 1, mask = 0;
    for (int j = 7; j >= 0; --j) {
      int bit = (c >> j) & 1;
      int fz = run_mode::gram.Forced(ctx);
      if (fz < 0) { mask |= 1u << j; ++freeb; }
      else if (fz != bit) { if (!viol) firstviol = lo + i; ++viol; }
      ctx += ctx + bit;
    }
    run_mode::gram.NextByte(c);
    fputc((int)mask, o);
  }
  fclose(o);
  printf("bytes %llu free bits %llu (%.3f per byte) violations %llu first at %llu\n",
         (unsigned long long)buf.size(), freeb, (double)freeb / buf.size(), viol, firstviol);
  return 0;
}
