#include "CrashScreenMark.h"

// Each of these functions exists only for its name. What keeps them apart in a Release build:
// - `noinline` and `used`: each one stays a function;
// - `disable_tail_calls`, and the write after the call: each one keeps its frame;
// - a different constant in each body: the linker cannot fold two into `<deduplicated_symbol>`.
// `Scripts/check-crash-screen-symbols.sh` checks a built app or dSYM for all of them.

struct walk {
    const char *text;
    size_t left;
    crash_screen_park park;
    void *context;
};

typedef void (*letter)(struct walk *);

static volatile unsigned sink;
static inline __attribute__((always_inline)) void next(struct walk *walk);

#define SCREEN_LETTER(NAME, CODE) \
    __attribute__((noinline, used, disable_tail_calls)) void screen_##NAME(struct walk *walk) { \
        sink = (CODE); \
        next(walk); \
        sink = (CODE) + 1000u; \
    }

void screen_a(struct walk *);
void screen_b(struct walk *);
void screen_c(struct walk *);
void screen_d(struct walk *);
void screen_e(struct walk *);
void screen_f(struct walk *);
void screen_g(struct walk *);
void screen_h(struct walk *);
void screen_i(struct walk *);
void screen_j(struct walk *);
void screen_k(struct walk *);
void screen_l(struct walk *);
void screen_m(struct walk *);
void screen_n(struct walk *);
void screen_o(struct walk *);
void screen_p(struct walk *);
void screen_q(struct walk *);
void screen_r(struct walk *);
void screen_s(struct walk *);
void screen_t(struct walk *);
void screen_u(struct walk *);
void screen_v(struct walk *);
void screen_w(struct walk *);
void screen_x(struct walk *);
void screen_y(struct walk *);
void screen_z(struct walk *);
void screen_A(struct walk *);
void screen_B(struct walk *);
void screen_C(struct walk *);
void screen_D(struct walk *);
void screen_E(struct walk *);
void screen_F(struct walk *);
void screen_G(struct walk *);
void screen_H(struct walk *);
void screen_I(struct walk *);
void screen_J(struct walk *);
void screen_K(struct walk *);
void screen_L(struct walk *);
void screen_M(struct walk *);
void screen_N(struct walk *);
void screen_O(struct walk *);
void screen_P(struct walk *);
void screen_Q(struct walk *);
void screen_R(struct walk *);
void screen_S(struct walk *);
void screen_T(struct walk *);
void screen_U(struct walk *);
void screen_V(struct walk *);
void screen_W(struct walk *);
void screen_X(struct walk *);
void screen_Y(struct walk *);
void screen_Z(struct walk *);
void screen_0(struct walk *);
void screen_1(struct walk *);
void screen_2(struct walk *);
void screen_3(struct walk *);
void screen_4(struct walk *);
void screen_5(struct walk *);
void screen_6(struct walk *);
void screen_7(struct walk *);
void screen_8(struct walk *);
void screen_9(struct walk *);
void screen__underscore(struct walk *);
void screen___then(struct walk *);
void screen___other(struct walk *);

static const letter letters[128] = {
    ['a'] = screen_a,
    ['b'] = screen_b,
    ['c'] = screen_c,
    ['d'] = screen_d,
    ['e'] = screen_e,
    ['f'] = screen_f,
    ['g'] = screen_g,
    ['h'] = screen_h,
    ['i'] = screen_i,
    ['j'] = screen_j,
    ['k'] = screen_k,
    ['l'] = screen_l,
    ['m'] = screen_m,
    ['n'] = screen_n,
    ['o'] = screen_o,
    ['p'] = screen_p,
    ['q'] = screen_q,
    ['r'] = screen_r,
    ['s'] = screen_s,
    ['t'] = screen_t,
    ['u'] = screen_u,
    ['v'] = screen_v,
    ['w'] = screen_w,
    ['x'] = screen_x,
    ['y'] = screen_y,
    ['z'] = screen_z,
    ['A'] = screen_A,
    ['B'] = screen_B,
    ['C'] = screen_C,
    ['D'] = screen_D,
    ['E'] = screen_E,
    ['F'] = screen_F,
    ['G'] = screen_G,
    ['H'] = screen_H,
    ['I'] = screen_I,
    ['J'] = screen_J,
    ['K'] = screen_K,
    ['L'] = screen_L,
    ['M'] = screen_M,
    ['N'] = screen_N,
    ['O'] = screen_O,
    ['P'] = screen_P,
    ['Q'] = screen_Q,
    ['R'] = screen_R,
    ['S'] = screen_S,
    ['T'] = screen_T,
    ['U'] = screen_U,
    ['V'] = screen_V,
    ['W'] = screen_W,
    ['X'] = screen_X,
    ['Y'] = screen_Y,
    ['Z'] = screen_Z,
    ['0'] = screen_0,
    ['1'] = screen_1,
    ['2'] = screen_2,
    ['3'] = screen_3,
    ['4'] = screen_4,
    ['5'] = screen_5,
    ['6'] = screen_6,
    ['7'] = screen_7,
    ['8'] = screen_8,
    ['9'] = screen_9,
    ['_'] = screen__underscore,
    ['/'] = screen___then,
};

static inline __attribute__((always_inline)) void next(struct walk *walk) {
    if (walk->left == 0) {
        walk->park(walk->context);
        return;
    }
    unsigned char character = (unsigned char)walk->text[--walk->left];
    letter function = character < 128 ? letters[character] : 0;
    (function ? function : screen___other)(walk);
}

SCREEN_LETTER(a, 1u)
SCREEN_LETTER(b, 2u)
SCREEN_LETTER(c, 3u)
SCREEN_LETTER(d, 4u)
SCREEN_LETTER(e, 5u)
SCREEN_LETTER(f, 6u)
SCREEN_LETTER(g, 7u)
SCREEN_LETTER(h, 8u)
SCREEN_LETTER(i, 9u)
SCREEN_LETTER(j, 10u)
SCREEN_LETTER(k, 11u)
SCREEN_LETTER(l, 12u)
SCREEN_LETTER(m, 13u)
SCREEN_LETTER(n, 14u)
SCREEN_LETTER(o, 15u)
SCREEN_LETTER(p, 16u)
SCREEN_LETTER(q, 17u)
SCREEN_LETTER(r, 18u)
SCREEN_LETTER(s, 19u)
SCREEN_LETTER(t, 20u)
SCREEN_LETTER(u, 21u)
SCREEN_LETTER(v, 22u)
SCREEN_LETTER(w, 23u)
SCREEN_LETTER(x, 24u)
SCREEN_LETTER(y, 25u)
SCREEN_LETTER(z, 26u)
SCREEN_LETTER(A, 27u)
SCREEN_LETTER(B, 28u)
SCREEN_LETTER(C, 29u)
SCREEN_LETTER(D, 30u)
SCREEN_LETTER(E, 31u)
SCREEN_LETTER(F, 32u)
SCREEN_LETTER(G, 33u)
SCREEN_LETTER(H, 34u)
SCREEN_LETTER(I, 35u)
SCREEN_LETTER(J, 36u)
SCREEN_LETTER(K, 37u)
SCREEN_LETTER(L, 38u)
SCREEN_LETTER(M, 39u)
SCREEN_LETTER(N, 40u)
SCREEN_LETTER(O, 41u)
SCREEN_LETTER(P, 42u)
SCREEN_LETTER(Q, 43u)
SCREEN_LETTER(R, 44u)
SCREEN_LETTER(S, 45u)
SCREEN_LETTER(T, 46u)
SCREEN_LETTER(U, 47u)
SCREEN_LETTER(V, 48u)
SCREEN_LETTER(W, 49u)
SCREEN_LETTER(X, 50u)
SCREEN_LETTER(Y, 51u)
SCREEN_LETTER(Z, 52u)
SCREEN_LETTER(0, 53u)
SCREEN_LETTER(1, 54u)
SCREEN_LETTER(2, 55u)
SCREEN_LETTER(3, 56u)
SCREEN_LETTER(4, 57u)
SCREEN_LETTER(5, 58u)
SCREEN_LETTER(6, 59u)
SCREEN_LETTER(7, 60u)
SCREEN_LETTER(8, 61u)
SCREEN_LETTER(9, 62u)
SCREEN_LETTER(_underscore, 63u)
SCREEN_LETTER(__then, 64u)
SCREEN_LETTER(__other, 65u)

__attribute__((noinline, used, disable_tail_calls))
void crash_screens_newest_first(const char *text, size_t length,
                                crash_screen_park park, void *context) {
    struct walk walk = { text, length, park, context };
    next(&walk);
    sink = 0;
}
