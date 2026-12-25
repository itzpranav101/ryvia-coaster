#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>
using namespace std; typedef double D;
struct P { D r, z; };
static D ss(D t) { t = t < 0 ? 0 : t > 1 ? 1 : t; return t * t * (3 - 2 * t); }
static D smax(D a, D b, D k) { D h = max(k - fabs(a - b), 0.0) / k; return max(a, b) + h * h * k * .25; }
static D bnd(D x, D y) { const D R = 42, q = 55.5 - R; D ax = fabs(x) - q, ay = fabs(y) - q; return hypot(max(ax, 0.0), max(ay, 0.0)) + min(max(ax, ay), 0.0) - R; }
static D hgt(D a, D r) { D c = fabs(sin(2 * a)); c = c * c * (1.6 - .6 * c); return 10.7 + (4.5 + 8 * c) * ss((r - 42) / (14 + 5 * c)); }
static D f(D a, D r, D z) { return smax((z - hgt(a, r)) * .72, bnd(r * cos(a), r * sin(a)), 7); }
template <class F> static D solve(D lo, D hi, F g) { for (int i = 0; i < 50; i++) { D m = (lo + hi) / 2; (g(m) < 0 ? lo : hi) = m; } return lo; }
constexpr int NU = 360, NV = 84;
int main(int, char **v) {
  vector<vector<P>> g(NU);
  const D ZM = 8.6, ZB = 2.7;
  for (int i = 0; i < NU; i++) {
    D a = 2 * M_PI * i / NU, rm = solve(43, 70, [&](D m) { return f(a, m, ZM); });
    D rb = solve(30, 70, [&](D m) { return bnd(m * cos(a), m * sin(a)) + 5.2; });
    vector<P> p; for (int k = 0; k < 300; k++) { D t = M_PI / 2 * k / 300; p.push_back({rb + (rm - rb) * sin(t), ZB + (ZM - ZB) * (1 - cos(t))}); }
    for (int k = 0; k < 500; k++) { D b = M_PI / 2 * k / 499, m = solve(0, 40, [&](D m) { return f(a, 47 + m * cos(b), ZM + m * sin(b)); }); p.push_back({47 + m * cos(b), ZM + m * sin(b)}); }
    for (int k = 1; k < 200; k++) { D r = 47 - 4.65 * k / 199; p.push_back({r, r > 42 ? hgt(a, r) : 10.7}); }
    vector<D> s(p.size()); for (size_t k = 1; k < p.size(); k++) s[k] = s[k - 1] + hypot(p[k].r - p[k - 1].r, p[k].z - p[k - 1].z);
    size_t j = 0; for (int n = 0; n < NV; n++) { D t = s.back() * n / (NV - 1); while (j + 2 < s.size() && s[j + 1] < t) j++; D w = (t - s[j]) / max(s[j + 1] - s[j], 1e-9); w = min(max(w, 0.0), 1.0); g[i].push_back({p[j].r + w * (p[j + 1].r - p[j].r), p[j].z + w * (p[j + 1].z - p[j].z)}); }
  }
  for (int n = 0; n < NV; n++) for (int c = 0; c < 2; c++) {
    D co[9]; for (int k = 0; k < 9; k++) { D x = 0; for (int i = 0; i < NU; i++) x += (c ? g[i][n].z : g[i][n].r) * cos(8 * M_PI * k * i / NU); co[k] = x * (k ? 2 : 1) / NU; }
    for (int i = 0; i < NU; i++) { D x = 0; for (int k = 0; k < 9; k++) x += co[k] * cos(8 * M_PI * k * i / NU); (c ? g[i][n].z : g[i][n].r) = x; }
  }
  auto at = [&](int i, int n, D *o) { i = (i + NU) % NU; D a = 2 * M_PI * i / NU; o[0] = g[i][n].r * cos(a); o[1] = g[i][n].r * sin(a); o[2] = g[i][n].z; };
  vector<float> vb; vector<uint32_t> ib;
  for (int i = 0; i < NU; i++) for (int n = 0; n < NV; n++) {
    D p[3], a[3], b[3], c[3], d[3]; at(i, n, p); at(i + 1, n, a); at(i - 1, n, b); at(i, min(n + 1, NV - 1), c); at(i, max(n - 1, 0), d);
    D u[3], w[3]; for (int k = 0; k < 3; k++) { u[k] = a[k] - b[k]; w[k] = c[k] - d[k]; }
    D m[3] = {u[1] * w[2] - u[2] * w[1], u[2] * w[0] - u[0] * w[2], u[0] * w[1] - u[1] * w[0]}, l = sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]);
    for (D x : p) vb.push_back((float)x); for (D x : m) vb.push_back((float)(x / l));
  }
  for (int i = 0; i < NU; i++) for (int n = 0; n + 1 < NV; n++) { uint32_t a = i * NV + n, b = ((i + 1) % NU) * NV + n; for (uint32_t x : {a, b, a + 1, a + 1, b, b + 1}) ib.push_back(x); }
  FILE *o = fopen(v[1], "wb"); uint32_t hd[2] = {(uint32_t)(vb.size() / 6), (uint32_t)ib.size()}; fwrite(hd, 4, 2, o); fwrite(vb.data(), 4, vb.size(), o); fwrite(ib.data(), 4, ib.size(), o); fclose(o);
  D zmax = 0, rmax = 0; for (auto &r : g) for (auto &p : r) zmax = max(zmax, p.z), rmax = max(rmax, p.r); printf("%u vertices, %u indices, highest %.2f mm, widest %.2f mm from the middle\n", hd[0], hd[1], zmax, rmax);
}
