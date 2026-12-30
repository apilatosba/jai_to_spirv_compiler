// the hyperbolic functions, ldexp, modf, frexp, mod, outerproduct, mul of a matrix and a scalar, and dot of integers

#scope_file

MOut :: (data: *TestData, v: f32x2) { OutF(data, v.x); OutF(data, v.y); }
MOut :: (data: *TestData, v: f32x3) { OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); }
MOut :: (data: *TestData, v: f32x4) { OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); OutF(data, v.w); }

MOut :: (data: *TestData, v: f64x2) { OutD(data, v.x); OutD(data, v.y); }
MOut :: (data: *TestData, v: f64x3) { OutD(data, v.x); OutD(data, v.y); OutD(data, v.z); }
MOut :: (data: *TestData, v: f64x4) { OutD(data, v.x); OutD(data, v.y); OutD(data, v.z); OutD(data, v.w); }

#scope_export

// f is 0, 0.5, ... 7.5
Math_Hyperbolic :: (data: *TestData) {
   using spirvIntrinsics;
   for data.f {
      OutF(data, sinh(it));
      OutF(data, cosh(-it));
      OutF(data, tanh(it - 3));
      OutF(data, asinh(3 - it));
      OutF(data, acosh(it + 1));
      OutF(data, atanh(it / 8));
   }
   MOut(data, tanh(f32x3.{ data.f[1], data.f[2], -data.f[3] }));
   MOut(data, acosh(f32x2.{ data.f[2], data.f[9] }));
} @gputest

Math_Ldexp :: (data: *TestData) {
   using spirvIntrinsics;
   for data.i  OutF(data, ldexp(data.f[3], it));
   for data.n  OutF(data, ldexp(-data.f[15], it));
   OutF(data, ldexp(data.f[0], data.i[5]));
   MOut(data, ldexp(f32x4.{ data.f[1], data.f[2], data.f[3], data.f[4] }, s32x4.{ data.i[1], data.n[2], data.i[0], data.i[7] }));
} @gputest

// a and b are different, so the result is not the same if the columns and the rows are swapped
Math_OuterProduct :: (data: *TestData) {
   using spirvIntrinsics;
   a := f32x4.{ data.f[1], data.f[2], data.f[3], data.f[4] };
   b := f32x4.{ data.f[5], -data.f[6], data.f[7], data.f[8] };
   m2 := outerproduct(a.xy, b.xy);
   m3 := outerproduct(a.xyz, b.xyz);
   m4 := outerproduct(a, b);
   MOut(data, m2[0]); MOut(data, m2[1]);
   MOut(data, m3[0]); MOut(data, m3[1]); MOut(data, m3[2]);
   MOut(data, m4[0]); MOut(data, m4[1]); MOut(data, m4[2]); MOut(data, m4[3]);
   MOut(data, mul(m3, f32x3.{ 1, 0, 0 }));
} @gputest

// the last ones dont fit in 32 bits, they wrap around like the multiplications do
Math_IntegerDot :: (data: *TestData) {
   using spirvIntrinsics;
   for data.i {
      n := data.n[it];
      u := data.u[it];
      Out(data, dot(s32x2.{ it, n }, s32x2.{ 3, 5 }));
      Out(data, dot(s32x3.{ it, n, 7 }, s32x3.{ n, -2, it }));
      Out(data, dot(s32x4.{ it, n, 7, -it }, s32x4.{ n, -2, it, 11 }));
      Out(data, dot(u32x2.{ u, 3 }, u32x2.{ 5, u }));
      Out(data, dot(u32x3.{ u, 3, 9 }, u32x3.{ 5, u, 1 }));
      Out(data, dot(u32x4.{ u, 3, 9, u }, u32x4.{ 5, u, 1, u }));
      Out(data, dot(s32x3.{ data.big, it, data.small }, s32x3.{ it, 1, n }));
      Out(data, dot(u32x3.{ data.ubig, u, data.ubig }, u32x3.{ u, 2, data.ubig }));
   }
} @gputest

Math_Modf :: (data: *TestData) {
   using spirvIntrinsics;
   for data.f {
      fraction, whole := modf(it * 1.75 - 5);
      OutF(data, fraction);
      OutF(data, whole);
      OutF(data, modf(-it)); // the first value
   }

   v := f32x3.{ data.f[7], -data.f[5], data.f[4] };
   fractions, wholes := modf(v);
   MOut(data, fractions);
   MOut(data, wholes);

   // to variables that exist, and only the first value
   p := cast(*f32x2) data.memory;
   w: f32x2;
   p.*, w = modf(f32x2.{ data.f[3], -data.f[11] });
   MOut(data, p.*);
   MOut(data, w);
   only := modf(f32x4.{ data.f[1], data.f[2], -data.f[3], data.f[4] });
   MOut(data, only);
} @gputest

Math_Frexp :: (data: *TestData) {
   using spirvIntrinsics;
   for data.f {
      x := (it - 2) * 13; // 0 too
      mantissa, exponent := frexp(x);
      OutF(data, mantissa);
      Out(data, exponent);
      Out(data, ldexp(mantissa, exponent) == x);
      m, e := frexp(it * 0.001);
      OutF(data, m);
      Out(data, e);
   }

   mantissas, exponents := frexp(f32x4.{ data.f[1], -data.f[2], data.f[0], data.f[15] * 1000000 });
   MOut(data, mantissas);
   Out(data, exponents.x); Out(data, exponents.y); Out(data, exponents.z); Out(data, exponents.w);
   MOut(data, frexp(f32x2.{ data.f[5], data.f[9] }));
} @gputest

// the four combinations of signs. no result is close to 0 or to y, where a rounding error would jump to the other one
Math_Mod :: (data: *TestData) {
   using spirvIntrinsics;
   for y: f32.[2, 0.77, -2, -0.77] {
      for data.f {
         x := it + 0.3;
         OutF(data, mod(x, y));
         OutF(data, mod(-x, y));
      }
   }
} @gputest

// mod of vectors, with a vector and with a scalar. % of integers has the sign of the left operand
Math_ModVector :: (data: *TestData) {
   using spirvIntrinsics;
   v := f32x4.{ data.f[11], -data.f[11], data.f[11], -data.f[11] };
   w := f32x4.{ 2, 2, -2, -2 };
   MOut(data, mod(v, w));
   MOut(data, mod(v, 3));
   MOut(data, mod(v.xyz, w.yzw));
   MOut(data, mod(f32x2.{ -0.25, 1.25 } + data.f[0], 1));
   i := s32x2.{ data.n[1], data.i[1] } % 4;
   Out(data, i.x);
   Out(data, i.y);
} @gputest

Math_ModF64 :: (data: *TestData) {
   using spirvIntrinsics;
   for y: f64.[2, 0.77, -2, -0.77] {
      for data.d {
         x := it + 0.3;
         OutD(data, mod(x, y));
         OutD(data, mod(-x, y));
      }
   }
   v := f64x3.{ data.d[3], -data.d[3], data.d[5] } + 0.3;
   a := mod(v, f64x3.{ 2, 2, -0.77 });
   OutD(data, a.x); OutD(data, a.y); OutD(data, a.z);
   b := mod(v, 0.77);
   OutD(data, b.x); OutD(data, b.y); OutD(data, b.z);
   c := mod(f64x4.{ xyz = v, w = -7.1 }, data.d[4] + 1);
   OutD(data, c.x); OutD(data, c.y); OutD(data, c.z); OutD(data, c.w);
   OutD(data, mod(data.d[3] + 0.3, 1));
   OutD(data, mod(-data.f[3] - 0.25, data.d[4] + 1)); // f32 and f64 is f64
   // the digits an f32 doesnt have: 1e9 + 0.25
   OutD(data, mod(data.d[0] + 1000000000.25, 1));
   Out(data, mod(data.d[0] + 1000000000.25, 1) == 0.25);
} @gputest

Math_F64Scalar :: (data: *TestData) {
   using spirvIntrinsics;
   for i: 0..3 {
      x := data.d[i * 2] * 1.37 - 2.2;
      OutD(data, floor(x));      OutD(data, ceil(x));    OutD(data, round(x));     OutD(data, trunc(x));
      OutD(data, frac(x));       OutD(data, abs(x));     OutD(data, sign(x));      OutD(data, saturate(x));
      OutD(data, min(x, 0.5));   OutD(data, max(x, 0));  OutD(data, clamp(x, -1, 1.5));
      OutD(data, lerp(x, 9, 0.25));  OutD(data, step(0.1, x));  OutD(data, smoothstep(-2.5, 2.5, x));
      OutD(data, sqrt(abs(x)));  OutD(data, inversesqrt(abs(x)));  OutD(data, ldexp(x, 40));
      fraction, whole := modf(x);
      OutD(data, fraction);      OutD(data, whole);
   }
   // halfway is rounded to even
   OutD(data, round(data.d[0] + 2.5));
   OutD(data, round(data.d[0] + 3.5));
   // the digits an f32 doesnt have
   big := data.d[0] + 1000000000.25;
   Out(data, floor(big) == 1000000000);
   Out(data, frac(big) == 0.25);
   Out(data, max(big, 1000000000) == big);
   Out(data, abs(sqrt(big) * sqrt(big) - big) < 0.00001);
} @gputest

Math_F64Vector :: (data: *TestData) {
   using spirvIntrinsics;
   v := f64x3.{ data.d[1], -data.d[3], data.d[6] } * 1.37 + 0.2;
   w := f64x3.{ data.d[5], data.d[2], -data.d[1] } + 0.6;
   MOut(data, floor(v));  MOut(data, ceil(v.xy));  MOut(data, round(v));  MOut(data, trunc(v));  MOut(data, frac(v));
   MOut(data, abs(v));    MOut(data, sign(v));     MOut(data, saturate(v));
   MOut(data, min(v, w)); MOut(data, max(v, w));   MOut(data, clamp(v, -1, 1.5));  MOut(data, clamp(v, w - 1, w));
   MOut(data, lerp(v, w, 0.25));   MOut(data, lerp(v, w, w));
   MOut(data, step(0.5, v));       MOut(data, smoothstep(-3, 3, v));
   MOut(data, sqrt(abs(v)));       MOut(data, inversesqrt(abs(v.yz)));
   MOut(data, ldexp(v, s32x3.{ 1, 2, -3 }));
   fraction, whole := modf(f64x4.{ xyz = v, w = -2.75 });
   MOut(data, fraction);           MOut(data, whole);
} @gputest

Math_F64Geometric :: (data: *TestData) {
   using spirvIntrinsics;
   v := f64x3.{ data.d[1], -data.d[3], data.d[6] } * 1.37 + 0.2;
   w := f64x3.{ data.d[5], data.d[2], -data.d[1] } + 0.6;
   OutD(data, dot(v, w));     OutD(data, dot(v.xy, w.yz));   OutD(data, length(v));   OutD(data, distance(v, w));
   MOut(data, cross(v, w));   MOut(data, normalize(v));      MOut(data, normalize(f64x4.{ xyz = w, w = 2 }));
   n := normalize(w);
   MOut(data, reflect(v, n));
   MOut(data, refract(normalize(v), n, 0.7));
} @gputest

// a scalar 0 is not here, the f64 frexp of the Math module of jai (0.3.003) never returns for it on the cpu
Math_F64Frexp :: (data: *TestData) {
   using spirvIntrinsics;
   for i: 1..7 {
      x := (data.d[i] + 1.1) * 1.37; // never 0
      mantissa, exponent := frexp(x);
      OutD(data, mantissa);  Out(data, exponent);
      mantissa, exponent = frexp(ldexp(-x, 100 * cast(s32) i - 400)); // most of these dont fit in an f32
      OutD(data, mantissa);  Out(data, exponent);
      OutD(data, ldexp(mantissa, exponent - 100 * cast(s32) i + 400));
   }
   OutD(data, frexp(data.d[3] + 5));
   v, e := frexp(f64x3.{ data.d[4], -data.d[5], ldexp(data.d[3], -300) });
   MOut(data, v);
   Out(data, e.x);  Out(data, e.y);  Out(data, e.z);
} @gputest

// nan, infinity and the biggest f64. the bits are only known at runtime
Math_F64IsNan :: (data: *TestData) {
   using spirvIntrinsics;
   bits := cast(*u64) data.memory;
   bits[0] = 0x7ff8_0000_0000_0000 + cast(u64) data.u[0];
   bits[1] = 0xfff0_0000_0000_0000 + cast(u64) data.u[0];
   bits[2] = 0x7fef_ffff_ffff_ffff + cast(u64) data.u[0];
   bits[3] = 0x7ff0_0000_0000_0001 + cast(u64) data.u[0];
   f := cast(*f64) data.memory;
   for i: 0..3  { Out(data, isnan(f[i])); Out(data, isinf(f[i])); }
   a := isnan(f64x3.{ f[0], f[1], f[2] });
   b := isinf(f64x3.{ f[0], f[1], f[2] });
   for i: 0..2  { Out(data, a[i]); Out(data, b[i]); }
} @gputest

Math_MatrixTimesScalar :: (data: *TestData) {
   using spirvIntrinsics;
   Do :: (data: *TestData, $M: Type, $columns: int) {
      using spirvIntrinsics;
      m: M;
      for c: 0..columns - 1  for r: 0..1  m[c][r] = data.f[c * 2 + r];
      a := mul(m, data.f[5]);
      b := mul(m, 2);
      for c: 0..columns - 1  for r: 0..1  { OutF(data, a[c][r]); OutF(data, b[c][r]); }
   }
   Do(data, mat2, 2);
   Do(data, mat3, 3);
   Do(data, mat4, 4);
   Do(data, f32x3x4, 4);
   m: mat2;
   m[0] = .{ data.f[1], data.f[2] };
   m[1] = .{ data.f[3], data.f[4] };
   MOut(data, mul(mul(m, -1), f32x2.{ 1, 10 }));
} @gputest
