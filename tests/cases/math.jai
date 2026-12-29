// the hyperbolic functions, ldexp, outerproduct and dot of integers

#scope_file

MOut :: (data: *TestData, v: f32x2) { OutF(data, v.x); OutF(data, v.y); }
MOut :: (data: *TestData, v: f32x3) { OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); }
MOut :: (data: *TestData, v: f32x4) { OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); OutF(data, v.w); }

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
