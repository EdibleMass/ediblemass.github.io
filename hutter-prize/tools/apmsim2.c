// Offline test: would extra calibration / re-mixing stages on the compressor's final probability save anything?
// Inputs: bits.bin (one 9-byte record per coded-path bit: u16 p0 (before the bit head), u16 p1 (after it),
// u32 p32 (final), u8 flag: 0/1 = coded bit, >= 0x80 = forced inside the coder), the coder stream, and a
// mask file with one byte per stream byte (bit j set = bit j of that byte went through the coder; the other
// bits were known from the grammar and have no record).
//   apmsim2 bits.bin stream lo hi maskfile masklo recoff [cost.f32]
//     maskfile starts at stream position masklo; the record of the first coder bit at masklo is recoff.
//     maskfile "-" means 8 records per byte from stream position 0.
//   apmsim2 --find bits.bin stream maskfile masklo cand_lo cand_hi    (search recoff by bit agreement)
// Everything simulated is causal (decodable) except the two lines marked in-sample.
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <stdint.h>
static inline double st(double p) { return log(p / (1.0 - p)); }
static inline double sq(double x) { return 1.0 / (1.0 + exp(-x)); }
static inline double cl(double p) { return p < 1e-10 ? 1e-10 : p > 1.0 - 1e-10 ? 1.0 - 1e-10 : p; }
static inline double cb(double p, int bit) { return -log2(bit ? p : 1.0 - p); }
#define NB 49                 /* interpolation knots over stretch in [-12, 12], step 0.5 */
typedef struct { float* t; size_t n; double rate; } Apm;
static void apm_init(Apm* a, size_t n, double rate) {
  a->n = n; a->rate = rate; a->t = malloc(n * NB * sizeof(float));
  for (size_t i = 0; i < n; i++) for (int j = 0; j < NB; j++) a->t[i * NB + j] = (float)sq(-12.0 + 0.5 * j);
}
static inline double apm_p(Apm* a, size_t cx, double s, int* j0, double* w) {
  if (s < -12.0) s = -12.0; if (s > 11.999) s = 11.999;
  double x = (s + 12.0) * 2.0; int j = (int)x; *j0 = j; *w = x - j;
  float* t = a->t + (cx % a->n) * NB;
  return t[j] * (1.0 - *w) + t[j + 1] * (*w);
}
static inline void apm_up(Apm* a, size_t cx, int j, double w, int bit) {
  float* t = a->t + (cx % a->n) * NB;
  t[j] += (float)((bit - t[j]) * a->rate * (1.0 - w));
  t[j + 1] += (float)((bit - t[j + 1]) * a->rate * w);
}
static int pc8(unsigned v) { int n = 0; while (v) { n += v & 1; v >>= 1; } return n; }

static int find_mode(int argc, char** argv) {
  if (argc < 8) return 1;
  FILE* fb = fopen(argv[2], "rb"); FILE* fs = fopen(argv[3], "rb"); FILE* fm = fopen(argv[4], "rb");
  long long masklo = atoll(argv[5]), clo = atoll(argv[6]), chi = atoll(argv[7]);
  enum { NBY = 4000 };
  unsigned char by[NBY], mk[NBY];
  fseeko(fs, masklo, SEEK_SET); if (fread(by, 1, NBY, fs) != NBY) return 2;
  if (fread(mk, 1, NBY, fm) != NBY) return 2;
  long long need = 0; for (int i = 0; i < NBY; i++) need += pc8(mk[i]);
  long long span = chi - clo + need + 16;
  unsigned char* fl = malloc(span);
  for (long long r = 0; r < span; r++) { unsigned char rec[9]; fseeko(fb, (clo + r) * 9, SEEK_SET); if (fread(rec, 1, 9, fb) != 9) { span = r; break; } fl[r] = rec[8]; }
  int found = 0;
  for (long long c = clo; c < chi && c - clo + need <= span; c++) {
    long long r = c - clo; int bad = 0, coded = 0;
    for (int i = 0; i < NBY && bad < 3; i++) for (int j = 7; j >= 0; j--) if (mk[i] >> j & 1) {
      int f = fl[r++]; if (f < 0x80) { coded++; if (f != ((by[i] >> j) & 1)) bad++; } }
    if (bad == 0) { printf("candidate recoff %lld: %d coded bits of the first %d bytes all agree\n", c, coded, NBY); found++; }
  }
  printf("%d candidate(s)\n", found);
  return 0;
}

int main(int argc, char** argv) {
  if (argc >= 2 && !strcmp(argv[1], "--find")) return find_mode(argc, argv);
  if (argc < 8) { fprintf(stderr, "usage: apmsim2 bits.bin stream lo hi maskfile masklo recoff [cost.f32]\n"); return 1; }
  FILE* fb = fopen(argv[1], "rb"); FILE* fs = fopen(argv[2], "rb");
  long long lo = atoll(argv[3]), hi = atoll(argv[4]), masklo = atoll(argv[6]), recoff = atoll(argv[7]);
  int nomask = !strcmp(argv[5], "-");
  FILE* fm = nomask ? NULL : fopen(argv[5], "rb");
  FILE* fc = argc > 8 ? fopen(argv[8], "rb") : NULL;
  if (!fb || !fs || (!nomask && !fm)) { fprintf(stderr, "cannot open inputs\n"); return 1; }
  fseeko(fb, 0, SEEK_END); long long nrec = ftello(fb) / 9;
  long long recstart;
  if (nomask) { recstart = lo * 8; }
  else {
    fseeko(fm, 0, SEEK_END); long long nm = ftello(fm); if (hi > masklo + nm) hi = masklo + nm;
    if (lo < masklo) { fprintf(stderr, "lo is before the mask file\n"); return 1; }
    recstart = recoff; fseeko(fm, 0, SEEK_SET);
    for (long long i = masklo; i < lo; i++) recstart += pc8((unsigned)getc(fm));
  }
  long long n = hi - lo; if (n <= 0) { fprintf(stderr, "range empty\n"); return 1; }
  unsigned char* mk = malloc(n + 8);
  if (nomask) memset(mk, 0xFF, n); else if (fread(mk, 1, n, fm) != (size_t)n) return 2;
  // clip the range to complete bytes present in bits.bin
  { long long r = recstart, i = 0; for (; i < n; i++) { r += pc8(mk[i]); if (r > nrec) break; } if (i < n) { n = i; hi = lo + n; } }
  long long pre = lo >= 4 ? 4 : lo; unsigned char* ctxb = malloc(n + 8);
  fseeko(fs, lo - pre, SEEK_SET); if (fread(ctxb, 1, n + pre, fs) != (size_t)(n + pre)) return 3;
  float* cost = NULL;
  if (fc) { cost = malloc(n * 4); fseeko(fc, lo * 4, SEEK_SET); size_t g = fread(cost, 4, n, fc); for (long long i = g; i < n; i++) cost[i] = -1; }
  fseeko(fb, recstart * 9, SEEK_SET); static char iobuf[1 << 20]; setvbuf(fb, iobuf, _IOFBF, sizeof iobuf);

  enum { K = 6 };
  const char* name[K] = {"bits so far in the byte", "+ previous byte", "+ previous 2 bytes (hashed)", "+ previous 3 bytes (hashed)", "bit position x pre-head probability bucket", "bits so far x class of previous byte"};
  Apm a[K]; double rate = 0.02;
  apm_init(&a[0], 256, rate); apm_init(&a[1], 65536, rate); apm_init(&a[2], 1 << 21, rate); apm_init(&a[3], 1 << 21, rate); apm_init(&a[4], 8 * 64, rate); apm_init(&a[5], 256 * 4, rate);
  double base = 0, c0 = 0, c1 = 0; double cs[K] = {0}, cm[K] = {0}; double call = 0;
  // online logistic mixer over [st(final), st(after head), st(before head), 1], weights selected by bits so far
  enum { NM = 3 }; const double mlr[NM] = {0.0003, 0.002, 0.01};
  static double mw[NM][256][4]; double cmix[NM] = {0};
  for (int m = 0; m < NM; m++) for (int c = 0; c < 256; c++) { mw[m][c][0] = 1.0; mw[m][c][1] = mw[m][c][2] = mw[m][c][3] = 0; }
  // recalibration tables: 192 stretch bins (step 0.25 over [-24, 24)) x 8 bit positions
  enum { SB = 192 };
  static double sn[8][SB], s1[8][SB], sc[8][SB];            // whole range: count, ones, cost under p
  static double hn[8][SB], h1[8][SB], hp[8][SB];            // first half: count, ones, sum of p
  double half_base = 0, half_tab = 0;
  long long bad = 0, forced = 0, coded = 0, known = 0, costbad = 0; double costmaxdev = 0;
  float* ks = malloc((size_t)n * 8 * sizeof(float)); unsigned char* kb = malloc((size_t)n * 8); long long kn = 0;
  long long firstbad = -1;
  for (long long i = 0; i < n; i++) {
    unsigned b1 = pre + i >= 1 ? ctxb[pre + i - 1] : 0, b2 = pre + i >= 2 ? ctxb[pre + i - 2] : 0, b3 = pre + i >= 3 ? ctxb[pre + i - 3] : 0;
    int byte = ctxb[pre + i]; unsigned c = 1; double bytecost = 0;
    int wcls = b1 >= 0x80 ? 3 : (b1 >= 'a' && b1 <= 'z') ? 2 : b1 == ' ' ? 1 : 0;
    int second = i >= n / 2;
    for (int k = 0; k < 8; k++) {
      int bit = (byte >> (7 - k)) & 1;
      if (!(mk[i] >> (7 - k) & 1)) { known++; c = c * 2 + bit; continue; }
      unsigned char r[9]; if (fread(r, 1, 9, fb) != 9) { fprintf(stderr, "bits.bin ended early\n"); return 4; }
      if (r[8] >= 0x80) { forced++; c = c * 2 + bit; continue; }
      coded++; if (r[8] != bit) { bad++; if (firstbad < 0) firstbad = lo + i; }
      unsigned p0 = r[0] | r[1] << 8, p1 = r[2] | r[3] << 8; uint32_t p32 = r[4] | r[5] << 8 | r[6] << 16 | (uint32_t)r[7] << 24;
      double praw = (p32 + 0.5) / 4294967296.0;
      double p = cl(praw), q0 = cl(p0 / 65536.0), q1 = cl(p1 / 65536.0);
      double cbit = cb(praw, bit); bytecost += cbit;
      base += cbit; c0 += cb(q0, bit); c1 += cb(q1, bit);
      double s = st(p), s0 = st(q0), sh = st(q1);
      ks[kn] = (float)s; kb[kn] = (unsigned char)(bit | k << 1); kn++;
      int sb = (int)floor((s < -24 ? -24 : s > 23.99 ? 23.99 : s) * 4 + 96);
      sn[k][sb]++; s1[k][sb] += bit; sc[k][sb] += cbit;
      if (!second) { hn[k][sb]++; h1[k][sb] += bit; hp[k][sb] += p; }
      else { double f = cl((h1[k][sb] + 4.0 * p) / (hn[k][sb] + 4.0)); half_base += cbit; half_tab += cb(f, bit); }
      size_t cx[K] = { c, c | b1 << 8, (c | b1 << 8) * 2654435761u + b2 * 40503u, ((c | b1 << 8) * 2654435761u + b2 * 40503u) * 31 + b3 * 7919u,
                       (size_t)k * 64 + (size_t)(p0 >> 10), c * 4 + wcls };
      double sum = s; int j[K]; double w[K], pa[K];
      for (int m = 0; m < K; m++) {
        pa[m] = cl(apm_p(&a[m], cx[m], s, &j[m], &w[m]));
        cs[m] += cb(pa[m], bit);                                       // stage output alone
        double pm = cl(sq(0.5 * s + 0.5 * st(pa[m])));                 // averaged with the input in the stretch domain
        cm[m] += cb(pm, bit);
        sum += st(pa[m]);
      }
      double pall = cl(sq(sum / (K + 1))); call += cb(pall, bit);
      for (int m = 0; m < K; m++) apm_up(&a[m], cx[m], j[m], w[m], bit);
      for (int m = 0; m < NM; m++) {
        double* ww = mw[m][c]; double x[4] = {s, sh, s0, 0.3};
        double dot = ww[0] * x[0] + ww[1] * x[1] + ww[2] * x[2] + ww[3] * x[3];
        double pm = cl(sq(dot)); cmix[m] += cb(pm, bit);
        double e = (bit - pm) * mlr[m]; for (int q = 0; q < 4; q++) ww[q] += e * x[q];
      }
      c = c * 2 + bit;
    }
    if (cost && cost[i] >= 0) { double d = fabs(bytecost - cost[i]); if (d > costmaxdev) costmaxdev = d; if (d > 1e-3 + 1e-4 * cost[i]) costbad++; }
  }
  printf("stream bytes [%lld, %lld): %lld; coded bits %lld, forced-in-coder bits %lld, grammar-known bits %lld\n", lo, hi, n, coded, forced, known);
  printf("alignment: coded bits that disagree with the stream %lld%s", bad, bad ? " (first at stream byte " : "");
  if (bad) printf("%lld)", firstbad);
  if (cost) printf("; bytes whose cost differs from the trace %lld (largest difference %.2g bits)", costbad, costmaxdev);
  printf("\n");
  printf("coded size of this range: final probability %.0f B (%.4f bits/byte); before the bit head %.0f B; after the bit head %.0f B\n", base / 8, base / n, c0 / 8, c1 / 8);
  for (int m = 0; m < K; m++) printf("  extra stage on [%s]: alone %+.0f B, averaged with the input %+.0f B\n", name[m], (cs[m] - base) / 8, (cm[m] - base) / 8);
  printf("  all six averaged with the input: %+.0f B\n", (call - base) / 8);
  for (int m = 0; m < NM; m++) printf("  online re-mix of the three pipeline stages (rate %g): %+.0f B\n", mlr[m], (cmix[m] - base) / 8);
  double g = 0, g1 = 0; static double an[SB], a1[SB], ac[SB];
  for (int k = 0; k < 8; k++) for (int b = 0; b < SB; b++) if (sn[k][b] > 0) {
    double f = s1[k][b] / sn[k][b]; double cf = 0;
    if (s1[k][b] > 0) cf -= s1[k][b] * log2(f); if (sn[k][b] - s1[k][b] > 0) cf -= (sn[k][b] - s1[k][b]) * log2(1 - f);
    g += sc[k][b] - cf; an[b] += sn[k][b]; a1[b] += s1[k][b]; ac[b] += sc[k][b];
  }
  for (int b = 0; b < SB; b++) if (an[b] > 0) { double f = a1[b] / an[b], cf = 0;
    if (a1[b] > 0) cf -= a1[b] * log2(f); if (an[b] - a1[b] > 0) cf -= (an[b] - a1[b]) * log2(1 - f); g1 += ac[b] - cf; }
  printf("  in-hindsight table replacing p by the observed frequency of its bin: %+.0f B (192 bins), %+.0f B (192 bins x 8 bit positions); positive = worse than p itself\n", -g1 / 8, -g / 8);
  printf("  recalibration table fitted on the first half, applied to the second half: %+.0f B on %.0f B\n", (half_tab - half_base) / 8, half_base / 8);
  // in-hindsight best affine recalibration p' = squash(a * stretch(p) + b): one (a, b) overall, and one per bit position
  { double tot[2] = {0, 0};
    for (int mode = 0; mode < 2; mode++) for (int kk = 0; kk < (mode ? 8 : 1); kk++) {
      double A = 1, B = 0;
      for (int it = 0; it < 25; it++) {
        double ga = 0, gb = 0, haa = 0, hab = 0, hbb = 0;
        for (long long q = 0; q < kn; q++) { if (mode && (kb[q] >> 1) != kk) continue;
          double x = ks[q], pp = sq(A * x + B), e = pp - (kb[q] & 1), w = pp * (1 - pp);
          ga += e * x; gb += e; haa += w * x * x; hab += w * x; hbb += w; }
        haa += 1e-9; hbb += 1e-9; double det = haa * hbb - hab * hab; if (det <= 0) break;
        double da = (ga * hbb - gb * hab) / det, db = (gb * haa - ga * hab) / det; A -= da; B -= db;
        if (fabs(da) < 1e-10 && fabs(db) < 1e-10) break;
      }
      double c_old = 0, c_new = 0;
      for (long long q = 0; q < kn; q++) { if (mode && (kb[q] >> 1) != kk) continue;
        double x = ks[q]; int bit = kb[q] & 1; c_old += cb(cl(sq(x)), bit); c_new += cb(cl(sq(A * x + B)), bit); }
      tot[mode] += c_old - c_new;
      if (!mode) printf("  in-hindsight best affine recalibration (one for all bits): a = %.5f, b = %+.5f, saves %.0f B\n", A, B, (c_old - c_new) / 8);
    }
    printf("  in-hindsight best affine recalibration per bit position (16 parameters): saves %.0f B\n", tot[1] / 8);
  }
  // calibration curve, coarse: 1-unit stretch bins
  printf("  calibration by predicted probability of a 1 (stretch bin: bits, predicted ones, actual ones, extra cost B):\n");
  for (int b = 0; b < SB; b += 8) { double nn = 0, o = 0, cc = 0, cf = 0, pe = 0;
    for (int q = b; q < b + 8; q++) { nn += an[q]; o += a1[q]; cc += ac[q]; pe += an[q] * sq((q - 96 + 0.5) / 4.0); }
    if (nn < 1) continue; double f = o / nn; if (o > 0) cf -= o * log2(f); if (nn - o > 0) cf -= (nn - o) * log2(1 - f);
    printf("    [%+3d,%+3d): %10.0f %12.1f %10.0f %8.0f\n", (b - 96) / 4, (b - 96) / 4 + 2, nn, pe, o, (cc - cf) / 8); }
  return 0;
}
