#!/usr/bin/env python3
"""Independent Ed25519 reference model and test-vector generator.

Pure Python integers + hashlib. Shares NO code with the RTL.
Verification follows RFC 8032 section 5.1.7 (strict decoding, S < L,
cofactorless equation [S]B = R + [k]A).

Run from the repo root:
    python3 -I rtl/crypto/ref/ed25519_ref.py [--seed N]
Writes rtl/crypto/ref/vectors.mem (read by tb_ed25519_ref.sv) and
rtl/crypto/ref/vectors.txt (human-readable list).

vectors.mem, one 32-bit hex word per line, per vector:
    expect(0/1), category, M(words), A[8], R[8], S[8], msg[M]
32-byte values are split into big-endian 32-bit words, the same packing as
rtl/crypto/scripts/build_mem.py.
"""
import argparse
import hashlib
import random
import struct

P = 2**255 - 19
L = 2**252 + 27742317777372353535851937790883648493
D = (-121665 * pow(121666, P - 2, P)) % P
I = pow(2, (P - 1) // 4, P)  # sqrt(-1)

CATS = ["RFC8032", "EMPTY_ENGINE", "VALID_BOUNDARY", "VALID_RANDOM",
        "FLIP_R", "FLIP_S", "FLIP_MSG", "FLIP_A", "WRONG_KEY", "S_GE_L",
        "NONCANON_A", "NONCANON_R", "XZERO_SIGN_A", "XZERO_SIGN_R",
        "INVALID_PT_A", "INVALID_PT_R", "SMALL_ORDER_A",
        # used only by wycheproof_to_vectors.py (appended, so existing indices are unchanged)
        "WYCHEPROOF_VALID", "WYCHEPROOF_INVALID", "WYCHEPROOF_ACCEPTABLE"]


def inv(x):
    return pow(x, P - 2, P)


def sha512_int(*parts):
    return int.from_bytes(hashlib.sha512(b"".join(parts)).digest(), "little")


# ---- curve (extended coordinates, RFC 8032 5.1.4) ---------------------------
def pt_add(a, b):
    x1, y1, z1, t1 = a
    x2, y2, z2, t2 = b
    A = (y1 - x1) * (y2 - x2) % P
    B = (y1 + x1) * (y2 + x2) % P
    C = t1 * 2 * D * t2 % P
    Dd = z1 * 2 * z2 % P
    E, F, G, H = B - A, Dd - C, Dd + C, B + A
    return (E * F % P, G * H % P, F * G % P, E * H % P)


def pt_neg(a):
    return ((-a[0]) % P, a[1], a[2], (-a[3]) % P)


def pt_mul(s, pt):
    q = (0, 1, 1, 0)
    while s > 0:
        if s & 1:
            q = pt_add(q, pt)
        pt = pt_add(pt, pt)
        s >>= 1
    return q


def pt_eq(a, b):
    return ((a[0] * b[2] - b[0] * a[2]) % P == 0 and
            (a[1] * b[2] - b[1] * a[2]) % P == 0)


def recover_x(y, sign):
    if y >= P:
        return None
    x2 = (y * y - 1) * inv(D * y * y + 1) % P
    if x2 == 0:
        return None if sign else 0
    x = pow(x2, (P + 3) // 8, P)
    if (x * x - x2) % P != 0:
        x = x * I % P
    if (x * x - x2) % P != 0:
        return None
    if (x & 1) != sign:
        x = P - x
    return x


GY = 4 * inv(5) % P
GX = recover_x(GY, 0)
G = (GX, GY, 1, GX * GY % P)


def encode(pt):
    zi = inv(pt[2])
    x, y = pt[0] * zi % P, pt[1] * zi % P
    return (y | ((x & 1) << 255)).to_bytes(32, "little")


def decode(b):
    if len(b) != 32:
        return None
    n = int.from_bytes(b, "little")
    y, sign = n & ((1 << 255) - 1), n >> 255
    x = recover_x(y, sign)
    if x is None:
        return None
    return (x, y, 1, x * y % P)


# ---- Ed25519 ----------------------------------------------------------------
def keygen(secret):
    h = hashlib.sha512(secret).digest()
    a = int.from_bytes(h[:32], "little")
    a &= (1 << 254) - 8
    a |= 1 << 254
    return a, h[32:], encode(pt_mul(a, G))


def sign(secret, msg):
    a, prefix, A = keygen(secret)
    r = sha512_int(prefix, msg) % L
    R = encode(pt_mul(r, G))
    k = sha512_int(R, A, msg) % L
    return R + ((r + k * a) % L).to_bytes(32, "little")


def verify(A, msg, sig, cofactored=False):
    """RFC 8032 5.1.7 with strict decoding. Returns True/False."""
    if len(sig) != 64 or len(A) != 32:
        return False
    Apt, Rpt = decode(A), decode(sig[:32])
    if Apt is None or Rpt is None:
        return False
    S = int.from_bytes(sig[32:], "little")
    if S >= L:
        return False
    k = sha512_int(sig[:32], A, msg) % L
    lhs = pt_mul(S, G)
    rhs = pt_add(Rpt, pt_mul(k, Apt))
    if cofactored:
        lhs, rhs = pt_mul(8, lhs), pt_mul(8, rhs)
    return pt_eq(lhs, rhs)


# ---- vector construction ----------------------------------------------------
def words(b):
    return list(struct.unpack(">%dI" % (len(b) // 4), b))


class Vectors:
    def __init__(self):
        self.v = []  # (cat, A, sig, msg, note)

    def add(self, cat, A, sig, msg, note=""):
        assert len(msg) % 4 == 0 and len(A) == 32 and len(sig) == 64
        self.v.append((CATS.index(cat), A, sig, msg, note))


def flip(b, bit):
    ba = bytearray(b)
    ba[bit // 8] ^= 1 << (bit % 8)
    return bytes(ba)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=20261221)
    ap.add_argument("--out", default="rtl/crypto/ref")
    args = ap.parse_args()
    rng = random.Random(args.seed)
    rb = lambda n: bytes(rng.getrandbits(8) for _ in range(n))
    V = Vectors()
    notes = []

    # 1. RFC 8032 vectors usable here (message length multiple of 4 bytes).
    #    The expected key/signature are written down from RFC 8032 section 7.1
    #    and are checked against the model below.
    rfc = [
        ("TEST 1 (empty msg, engine-only)", "EMPTY_ENGINE",
         "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",
         "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "",
         "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
         "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"),
        ("TEST SHA(abc) (64 B)", "RFC8032",
         "833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42",
         "ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf",
         "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a"
         "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
         "dc2a4459e7369633a52b1bf277839a00201009a3efbf3ecb69bea2186c26b589"
         "09351fc9ac90b3ecfdfbc7c66431e0303dca179c138ac17ad9bef1177331a704"),
    ]
    rfc_ok = 0
    for name, cat, sk, pk, m, sg in rfc:
        sk, pk, m, sg = map(bytes.fromhex, (sk, pk, m, sg))
        good = keygen(sk)[2] == pk and sign(sk, m) == sg and verify(pk, m, sg)
        rfc_ok += good
        notes.append("%s: model reproduces RFC key+signature: %s" % (name, good))
        if good:
            V.add(cat, pk, sg, m, name)
    unsupported = ["RFC TEST 2 (1 B)", "RFC TEST 3 (2 B)", "RFC TEST 1023 (1023 B)"]

    # 2. Valid, block-boundary lengths. Hashed words T = 16 + M (R, A, M).
    #    SHA-512 block = 32 words; padding overflows when T mod 32 >= 28.
    bases = []
    Ts = [17, 27, 28, 29, 30, 31] + [32 * j + k for j in (1, 2, 3)
                                       for k in (0, 1, 27, 28, 29, 31)]
    for T in Ts:
        m = rb(4 * (T - 16))
        sk = rb(32)
        A = keygen(sk)[2]
        sg = sign(sk, m)
        V.add("VALID_BOUNDARY", A, sg, m, "T=%d words hashed" % T)
        bases.append((sk, A, m, sg))

    # 3. Valid random.
    for _ in range(16):
        m = rb(4 * rng.randint(1, 200))
        sk = rb(32)
        A = keygen(sk)[2]
        sg = sign(sk, m)
        V.add("VALID_RANDOM", A, sg, m)
        bases.append((sk, A, m, sg))

    # 4. Single-bit flips and wrong key on 12 random bases.
    for sk, A, m, sg in rng.sample(bases, 12):
        V.add("FLIP_R", A, flip(sg, rng.randrange(0, 256)), m)
        V.add("FLIP_S", A, flip(sg, 256 + rng.randrange(0, 256)), m)
        V.add("FLIP_MSG", A, sg, flip(m, rng.randrange(0, 8 * len(m))))
        V.add("FLIP_A", flip(A, rng.randrange(0, 256)), sg, m)
    for sk, A, m, sg in rng.sample(bases, 6):
        V.add("WRONG_KEY", keygen(rb(32))[2], sg, m)

    # 5. S >= L (valid math, non-canonical scalar).
    for sk, A, m, sg in rng.sample(bases, 3):
        S = int.from_bytes(sg[32:], "little")
        for name, s2 in (("S+L", S + L), ("S=L", L), ("S=2^256-1", 2**256 - 1)):
            if s2 < 2**256:
                V.add("S_GE_L", A, sg[:32] + s2.to_bytes(32, "little"), m, name)

    # 6. Non-canonical / x=0-with-sign encodings. These are built so that a
    #    LAX decoder (reduce y mod p, ignore the x=0 sign rule) would accept.
    ident_alias = (P + 1).to_bytes(32, "little")                  # y=p+1 -> y=1
    ident_sign = bytearray(32); ident_sign[0] = 1; ident_sign[31] = 0x80  # y=1, sign=1
    ident_sign = bytes(ident_sign)
    for sk, A, m, sg in rng.sample(bases, 2):
        Sv = rng.randrange(1, L)
        Rg = encode(pt_mul(Sv, G))
        for cat, Abytes in (("NONCANON_A", ident_alias), ("XZERO_SIGN_A", ident_sign)):
            V.add(cat, Abytes, Rg + Sv.to_bytes(32, "little"), m, "A=identity alias")
        a, _, Ahonest = keygen(sk)
        for cat, Rbytes in (("NONCANON_R", ident_alias), ("XZERO_SIGN_R", ident_sign)):
            k = sha512_int(Rbytes, Ahonest, m) % L
            V.add(cat, Ahonest, Rbytes + ((k * a) % L).to_bytes(32, "little"), m,
                  "R=identity alias")

    # 7. Invalid points (no square root).
    def bad_y():
        while True:
            y = rng.randrange(2, P)
            if recover_x(y, 0) is None:
                return y.to_bytes(32, "little")
    for sk, A, m, sg in rng.sample(bases, 3):
        V.add("INVALID_PT_A", bad_y(), sg, m)
        V.add("INVALID_PT_R", A, bad_y() + sg[32:], m)

    # 8. Small-order public keys with signatures valid under the cofactorless
    #    equation (RFC 8032 does not require rejecting them).
    tors = {}
    while len(tors) < 8:
        y = rng.randrange(2, P)
        x = recover_x(y, 0)
        if x is None:
            continue
        T = pt_mul(L, (x, y, 1, x * y % P))
        tors[encode(T)] = T
    for Tb, T in sorted(tors.items()):
        m = rb(4 * rng.randint(1, 8))
        order = next(o for o in (1, 2, 4, 8) if pt_eq(pt_mul(o, T), (0, 1, 1, 0)))
        done = False
        while not done:
            Sv = rng.randrange(1, L)
            for j in range(order):
                Rb = encode(pt_add(pt_mul(Sv, G), pt_neg(pt_mul(j, T))))
                if sha512_int(Rb, Tb, m) % L % order == j:
                    V.add("SMALL_ORDER_A", Tb, Rb + Sv.to_bytes(32, "little"), m,
                          "order %d" % order)
                    done = True
                    break

    # ---- expected verdicts, cross-checks, output ----------------------------
    exp = [verify(A, m, sg) for _, A, sg, m, _ in V.v]
    try:
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
        from cryptography.exceptions import InvalidSignature
        chk_cats = {"RFC8032", "EMPTY_ENGINE", "VALID_BOUNDARY", "VALID_RANDOM",
                    "FLIP_R", "FLIP_S", "FLIP_MSG", "FLIP_A", "WRONG_KEY", "S_GE_L"}
        disagree = checked = 0
        for e, (c, A, sg, m, _) in zip(exp, V.v):
            if CATS[c] not in chk_cats:
                continue
            checked += 1
            try:
                Ed25519PublicKey.from_public_bytes(A).verify(sg, m)
                lib = True
            except (InvalidSignature, ValueError):
                lib = False
            disagree += (lib != e)
        notes.append("cross-check vs 'cryptography': %d vectors, %d disagreements"
                     % (checked, disagree))
    except ImportError:
        notes.append("cross-check vs 'cryptography': NOT RUN (package missing)")

    with open(args.out + "/vectors.mem", "w") as f, \
         open(args.out + "/vectors.txt", "w") as t:
        t.write("idx expect category M_words note\n")
        for i, (e, (c, A, sg, m, note)) in enumerate(zip(exp, V.v)):
            rec = [int(e), c, len(m) // 4] + words(A) + words(sg[:32]) + \
                  words(sg[32:]) + words(m)
            f.write("".join("%08x\n" % w for w in rec))
            t.write("%d %d %s %d %s\n" % (i, int(e), CATS[c], len(m) // 4, note))

    pos, neg = sum(exp), len(exp) - sum(exp)
    print("seed:", args.seed)
    print("vectors:", len(exp), "| expect-accept:", pos, "| expect-reject:", neg)
    for c in CATS:
        n = [e for e, v in zip(exp, V.v) if CATS[v[0]] == c]
        print("  %-16s %3d (accept %d)" % (c, len(n), sum(n)))
    print("unsupported (message length not a multiple of 4 B):", ", ".join(unsupported))
    print("not run: Wycheproof (vectors not available offline)")
    for n in notes:
        print(n)


if __name__ == "__main__":
    main()
