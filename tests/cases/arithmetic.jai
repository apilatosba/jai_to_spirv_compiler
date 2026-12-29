// arithmetic, shifts and conversions of every integer size

#scope_file

ARotate :: (data: *TestData, x: $T, n: $N) {
   Out(data, cast(s64) (x <<< n));
   Out(data, cast(s64) (x >>> n));
}
ALogical :: (data: *TestData, id: s32, value: bool) -> bool { Out(data, id); return value; }
AIndex :: (data: *TestData, i: s32) -> s32 { Out(data, 100 + i); return i; }
ARightChanges :: (i: *s32) -> bool { i.* += 1; return true; }
ABools :: struct { a: bool; b: [3] bool; v: bool3; }
AFlags :: enum_flags u32 { A; B; C; }
AROTATE_U32 : u32 : 0x80000005;
AROTATE_U8  : u8  : 0x83;
AROTATE_S32 : s32 : -5;
AROTATED_COUNT :: AROTATE_U32 <<< 1;

#scope_export

Arithmetic_O1 :: (data: *TestData) {
   for a: data.n {
      for b: data.i {
         if b == 0 continue;
         if b > 4 || a < -8 break;
         Out(data, a / b);
         Out(data, a % b);
         Out(data, a % -b);
      }
   }
} @gputest

Arithmetic_O2 :: (data: *TestData) {
   a: s8 = data.b8[0];
   b: s8 = 100;
   c := a * b;
   Out(data, cast(s32) c);
   d: u8 = data.ub8[2];
   d += 5;
   Out(data, cast(s32) d);
   e: s16 = 30000;
   e += e;
   Out(data, cast(s32) e);
   f := cast(u16) 65535;
   f *= f;
   Out(data, cast(s32) f);
} @gputest

Arithmetic_O4 :: (data: *TestData) {
   for data.i {
      Out(data, data.n[4] << it);
      Out(data, data.n[4] >> it);
      Out(data, data.ubig >> it);
      Out(data, data.ulbig >> it);
   }
} @gputest

Arithmetic_O5 :: (data: *TestData) {
   Out(data, cast,trunc(u8) data.n[3] == 253);
   Out(data, cast(s64) data.n[2]);
   Out(data, cast(s32) data.b8[1]);
   Out(data, cast,trunc(s8) data.ubig == -1);
   Out(data, cast,no_check(u32) data.n[1]);
   Out(data, cast(u64) data.ubig);
   Out(data, cast,no_check(u64) data.n[1]);
   Out(data, cast(s32) data.f[3]);
   Out(data, cast(s32) -data.f[3]);
   OutF(data, cast(f32) data.ubig);
   OutF(data, cast(f32) data.b8[0]);
   Out(data, cast(s64) data.d[7]);
} @gputest

Arithmetic_O7 :: (data: *TestData) {
   Out(data, data.i[5] & 4 == 4);
   Out(data, data.i[5] | 8);
   Out(data, data.i[5] ^ 1);
   Out(data, ~data.i[5]);
   Out(data, -data.i[5]);
   Out(data, !data.yes);
   Out(data, data.yes == data.no);
   Out(data, data.yes & data.no);
   Out(data, data.yes | data.no);
   Out(data, data.yes ^ data.yes);
} @compileerror @"operator & of bool is not supported"

Arithmetic_O12 :: (data: *TestData) {
   data.no = data.i[3] > 2;
   b: struct {
      a: bool;
      b: bool;
      c: s8;
   };
   b.b = true;
   b.c = -3;
   p := cast(*type_of(b)) data.memory;
   p.* = b;
   Out(data, p.b);
   Out(data, p.a);
   Out(data, cast(s32) p.c);
} @gputest

Arithmetic_O13 :: (data: *TestData) {
   x: u8 = 200;
   Out(data, x > 100);
   y: s8 = -5;
   Out(data, y < 3);
   Out(data, cast(s32) (y >> 1));
   Out(data, cast(s32) (x >> 1));
   Out(data, cast(s32) (x << 1));
   Out(data, cast(s32) (y / 2));
   z: s16 = data.w16[0];
   Out(data, z < data.w16[5]);
   Out(data, cast(s32) (z % 3));
} @gputest

Arithmetic_O14 :: (data: *TestData) {
   x := data.i[3];
   y := x;
   x = 9;
   Out(data, y);
   a := data.pairs[2];
   data.pairs[2].a = 0;
   Out(data, a.a);
   b := a;
   a.a = 1;
   Out(data, b.a);
   arr := data.i;
   data.i[3] = 44;
   Out(data, arr[3]);
} @gputest

Arithmetic_E1 :: (data: *TestData) {
   for a: 0..7 for b: 1..3 {
      x := data.n[a];
      y := data.i[b];
      Out(data, x % y);
      Out(data, x / y);
      Out(data, x % -y);
      Out(data, -x % y);
      Out(data, -x / -y);
   }
} @gputest

Arithmetic_E2 :: (data: *TestData) {
   for data.b8 {
      Out(data, cast(s32) (it % 3));
      Out(data, cast(s32) (it / 2));
      Out(data, cast(s32) (it >> 1));
   }
   for data.l {
      x := it - 4;
      Out(data, x % 3);
      Out(data, x / 3);
      Out(data, x % -2);
   }
   x := data.n[7];
   x %= 4;
   Out(data, x);
} @gputest

Arithmetic_E3 :: (data: *TestData) {
   v := s32x3.{data.n[7], data.n[5], 9};
   w := s32x3.{3, 2, -4};
   r := v % w;
   Out(data, r.x);
   Out(data, r.y);
   Out(data, r.z);
   r = v / w;
   Out(data, r.x);
   Out(data, r.y);
   Out(data, r.z);
} @gputest

Arithmetic_E4 :: (data: *TestData) {
   x := data.ulbig;
   OutF(data, cast(f32) x);
   OutD(data, cast(f64) (x - 5));
   OutF(data, cast(f32) data.ubig);
   OutF(data, cast(f32) (data.big - 64));
   OutF(data, cast(f32) data.b8[0]);
   OutF(data, cast(f32) data.ub8[0]);
   OutF(data, cast(f32) data.w16[3]);
} @gputest

Arithmetic_E5 :: (data: *TestData) {
   Out(data, cast(s32) data.f[3]);
   Out(data, cast(s32) -data.f[3]);
   Out(data, cast(u32) data.f[5]);
   Out(data, cast(s64) -data.d[3]);
   Out(data, cast(s32) (data.f[1] * 3));
   Out(data, cast(s64) (cast(f32) data.i[7] * 1000000000.0));
} @gputest

Arithmetic_E6 :: (data: *TestData) {
   a: f32 = 0.1;
   b := a * 3.0;
   OutF(data, b);
   K :: 1.0 / 3.0;
   OutF(data, K * data.f[2]);
   D : f64 : 1.0 / 3.0;
   OutD(data, D * data.d[2]);
   I :: 7 / 2;
   Out(data, I);
   J :: -7 / 2;
   Out(data, J);
   M :: -7 % 3;
   Out(data, M);
   S :: 1 << 40;
   Out(data, S);
   U : u32 : 5 - 3;
   Out(data, U);
   Out(data, -7 % 3 + data.i[0]);
   L :: 0xFFFF_FFFF;
   Out(data, L + data.l[1]);
} @gputest

Arithmetic_E7 :: (data: *TestData) {
   A :: -8 >> 1;
   Out(data, A);
   B : u32 : 0xF000_0000 >> 4;
   Out(data, B);
   C :: 3.0 > 2;
   Out(data, C);
   D :: !C || 5 == 5;
   Out(data, D);
   E : s8 : -3;
   Out(data, cast(s32) E / 2);
   F :: ~5;
   Out(data, F);
   G : u8 : 200;
   x: s32 = G;
   Out(data, x);
   H :: cast(s32) 3.7;
   Out(data, H);
} @gputest

Arithmetic_E8 :: (data: *TestData) {
   s := data.i[8];
   Out(data, 1 << s);
   Out(data, data.i[1] << (s * 4));
   Out(data, data.n[8] >> (s * 4));
   Out(data, data.u[1] << (s * 4));
   Out(data, data.ubig >> (s * 4));
   Out(data, data.l[1] << s * 8);
   Out(data, cast(s32) (data.ub8[3] << s));
} @gputest

// the bits are rotated (also the sign), and the amount wraps around the bit size
Arithmetic_RotateSizes :: (data: *TestData) {
   for n: s32.[0, 1, 7, 8, 9, 15, 16, 31, 32, 33, 63, 64, 65, 300] {
      ARotate(data, data.small + 5, n);
      ARotate(data, data.ubig - 6, n);
   }
   for n: s32.[0, 1, 7, 8, 9, 300] {
      ARotate(data, data.b8[1], n);
      ARotate(data, data.ub8[2], n);
      ARotate(data, data.n[3], n);
      ARotate(data, data.uw16[5], n);
      ARotate(data, data.w16[1], n);
   }
} @gputest

Arithmetic_Rotate64 :: (data: *TestData) {
   for n: s32.[0, 1, 31, 32, 33, 63, 64, 65, 300] {
      Out(data, data.l[1] <<< n);
      Out(data, (data.l[1] - 7) >>> n);
      Out(data, (data.ulbig - 9) <<< n);
      Out(data, (data.ulbig - 9) >>> n);
   }
} @gputest

// x <<< -1 is x >>> 1. the amount can be of any integer type
Arithmetic_RotateNegativeAndAmountTypes :: (data: *TestData) {
   for data.n {
      ARotate(data, data.i[5], it);
      ARotate(data, data.ub8[1], it);
   }
   ARotate(data, data.i[5], data.b8[1]);
   ARotate(data, data.i[5], data.ub8[1]);
   ARotate(data, data.i[5], data.uw16[3]);
   ARotate(data, data.i[5], data.l[2]);
   ARotate(data, data.ub8[3], data.ulbig);
   ARotate(data, data.i[5], data.ubig);
   ARotate(data, data.i[5], data.small);
   Out(data, data.l[3] <<< data.b8[2]);
   Out(data, data.l[3] >>> data.ub8[2]);
} @gputest

Arithmetic_RotateAssign :: (data: *TestData) {
   u := data.u[5];
   u <<<= 30;
   Out(data, u);
   u >>>= data.n[3];
   Out(data, u);
   data.ub8[1] <<<= 3;
   data.b8[AIndex(data, 2)] >>>= AIndex(data, 1);
   data.w16[1] <<<= data.i[9];
   data.ulbig -= 77;
   data.ulbig >>>= data.i[12];
   s := data.b8[1];
   s <<<= data.i[15] * 20;
   Out(data, s);
} @gputest

Arithmetic_RotateConstants :: (data: *TestData) {
   Out(data, AROTATE_U32 <<< 1);
   Out(data, AROTATE_U32 >>> 33);
   Out(data, cast(u32) (AROTATE_U8 <<< 9));
   Out(data, cast(u32) (AROTATE_U8 >>> 1));
   Out(data, AROTATE_S32 >>> 1);
   Out(data, AROTATE_S32 <<< 32);
   Out(data, 5 <<< 63);
   Out(data, 6 >>> 1);
   a: [AROTATED_COUNT] s32;
   Out(data, a.count);
   Out(data, data.i[5] <<< 30);
   Out(data, cast(u32) (data.ub8[0] >>> 1));
   if data.i[11] == { case xx AROTATED_COUNT; Out(data, 1); case; Out(data, 2); }
} @gputest

Arithmetic_RotateEnum :: (data: *TestData) {
   f := AFlags.B;
   f = f <<< data.i[1];
   Out(data, f == .C);
   f >>>= 2;
   Out(data, cast(u32) f);
} @gputest

// the right side is only evaluated if it is needed, the left side is evaluated once and first
Arithmetic_LogicalAssign :: (data: *TestData) {
   b := data.yes;
   b &&= ALogical(data, 1, true);   Out(data, b);
   b &&= ALogical(data, 2, false);  Out(data, b);
   b &&= ALogical(data, 3, true);   Out(data, b);
   b ||= ALogical(data, 4, false);  Out(data, b);
   b ||= ALogical(data, 5, true);   Out(data, b);
   b ||= ALogical(data, 6, true);   Out(data, b);
   b &&= data.i[3] > 2 && ALogical(data, 7, true);  Out(data, b);
   b &&= !(data.i[3] > 2) || data.no;               Out(data, b);
} @gputest

Arithmetic_LogicalAssignMemory :: (data: *TestData) {
   s: ABools;
   s.a ||= data.yes;
   s.b[AIndex(data, 1)] ||= ALogical(data, 1, true);
   s.b[AIndex(data, 1)] ||= ALogical(data, 2, true);
   s.b[AIndex(data, 2)] &&= ALogical(data, 3, true);
   s.v.y ||= s.b[1];
   Out(data, s.a); Out(data, s.b[0]); Out(data, s.b[1]); Out(data, s.b[2]); Out(data, s.v.x); Out(data, s.v.y);
   p := cast(*ABools) data.memory;
   p.a ||= data.yes;
   p.b[data.i[2]] ||= p.a;
   p.a &&= data.no;
   data.no ||= p.b[2];
   data.yes &&= p.a;
} @gputest

Arithmetic_LogicalAssignInLoop :: (data: *TestData) {
   any := false;
   all := true;
   for data.i {
      any ||= it == 3;
      all &&= it < 5;
      if any && !all { Out(data, it); break; }
      any &&= ifx it == 4 then ALogical(data, it, false) else true;
   }
   Out(data, any);
   Out(data, all);
} @gputest

// the right side changes the index of the left side, the address is evaluated before it
Arithmetic_LogicalAssignChangesTarget :: (data: *TestData) {
   s: ABools;
   i := data.i[1];
   s.b[i] ||= ARightChanges(*i);
   Out(data, i); Out(data, s.b[1]); Out(data, s.b[2]);
} @gputest

Arithmetic_FineDerivativeInCompute :: (data: *TestData) {
   using spirvIntrinsics;
   OutF(data, ddxfine(data.f[1]));
} @compileerror @"ddxfine only exists in fragment shaders"
