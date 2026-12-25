// arithmetic, shifts and conversions of every integer size

#scope_file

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
   Out(data, data.i[5] <<< 30);
   Out(data, data.ub8[0] >>> 1 == 126);
} @compileerror @"operator ROTATE_LEFT is not supported in a shader"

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
