// comparisons of vectors. they are componentwise, the result is a vector of bools

#scope_file

VMask :: (v: bool2) -> s32 { return (ifx v.x then cast(s32) 1 else 0) | (ifx v.y then cast(s32) 2 else 0); }
VMask :: (v: bool3) -> s32 { return VMask(v.xy) | (ifx v.z then cast(s32) 4 else 0); }
VMask :: (v: bool4) -> s32 { return VMask(v.xyz) | (ifx v.w then cast(s32) 8 else 0); }

VCompare :: (data: *TestData, a: $A, b: $B) {
   Out(data, VMask(a < b));
   Out(data, VMask(a > b));
   Out(data, VMask(a <= b));
   Out(data, VMask(a >= b));
   Out(data, VMask(a == b));
   Out(data, VMask(a != b));
}

// every operator: vector and vector, vector and scalar, scalar and vector. of 2, 3 and 4 components
VCompareAll :: (data: *TestData, a: $V, b: V, s: $S) {
   VCompare(data, a.xy, b.xy);     VCompare(data, a.xy, s);     VCompare(data, s, a.xy);
   VCompare(data, a.xyz, b.xyz);   VCompare(data, a.xyz, s);    VCompare(data, s, a.xyz);
   VCompare(data, a, b);           VCompare(data, a, s);        VCompare(data, s, a);
}

VNext :: (data: *TestData) -> f32 { data.i[0] += 1; Out(data, data.i[0]); return data.f[data.i[0]]; }
VNext3 :: (data: *TestData) -> f32x3 { x := VNext(data); return f32x3.{ x, 1, 2 }; }

VS :: struct { v: f32x3; b: bool3; }

#scope_export

VectorComparisons_u8 :: (data: *TestData) { VCompareAll(data, u8x4.{ data.ub8[1], data.ub8[2], data.ub8[3], data.ub8[4] }, u8x4.{ data.ub8[4], data.ub8[2], data.ub8[1], data.ub8[5] }, data.ub8[2]); } @gputest
VectorComparisons_s8 :: (data: *TestData) { VCompareAll(data, s8x4.{ data.b8[1], data.b8[2], data.b8[3], data.b8[4] }, s8x4.{ data.b8[4], data.b8[2], data.b8[1], data.b8[5] }, data.b8[2]); } @gputest
VectorComparisons_u16 :: (data: *TestData) { VCompareAll(data, u16x4.{ data.uw16[1], data.uw16[2], data.uw16[3], data.uw16[4] }, u16x4.{ data.uw16[4], data.uw16[2], data.uw16[1], data.uw16[5] }, data.uw16[2]); } @gputest
VectorComparisons_s16 :: (data: *TestData) { VCompareAll(data, s16x4.{ data.w16[1], data.w16[2], data.w16[3], data.w16[4] }, s16x4.{ data.w16[4], data.w16[2], data.w16[1], data.w16[5] }, data.w16[2]); } @gputest
VectorComparisons_s32 :: (data: *TestData) { VCompareAll(data, s32x4.{ data.n[1], data.n[2], data.n[3], data.n[4] }, s32x4.{ data.n[4], data.n[2], data.n[1], data.n[5] }, data.n[2]); } @gputest
VectorComparisons_u32 :: (data: *TestData) { VCompareAll(data, u32x4.{ data.u[1], data.u[2], data.u[3], data.u[4] }, u32x4.{ data.u[4], data.u[2], data.u[1], data.u[5] }, data.u[2]); } @gputest
VectorComparisons_s64 :: (data: *TestData) { VCompareAll(data, s64x4.{ data.l[1], data.l[2], data.l[3], data.l[4] }, s64x4.{ data.l[4], data.l[2], data.l[1], data.l[5] }, data.l[2]); } @gputest
VectorComparisons_u64 :: (data: *TestData) { VCompareAll(data, u64x4.{ cast(u64) data.u[1], cast(u64) data.u[2], cast(u64) data.u[3], cast(u64) data.u[4] }, u64x4.{ cast(u64) data.u[4], cast(u64) data.u[2], cast(u64) data.u[1], cast(u64) data.u[5] }, cast(u64) data.u[2]); } @gputest
VectorComparisons_f32 :: (data: *TestData) { VCompareAll(data, f32x4.{ data.f[1], data.f[2], data.f[3], data.f[4] }, f32x4.{ data.f[4], data.f[2], data.f[1], data.f[5] }, data.f[2]); } @gputest
VectorComparisons_f64 :: (data: *TestData) { VCompareAll(data, f64x4.{ data.d[1], data.d[2], data.d[3], data.d[4] }, f64x4.{ data.d[4], data.d[2], data.d[1], data.d[5] }, data.d[2]); } @gputest

// the extreme values: signed and unsigned are different instructions
VectorComparisons_Signedness :: (data: *TestData) {
   VCompare(data, s32x2.{ data.big, data.small }, s32x2.{ data.small, data.big });
   VCompare(data, s32x2.{ data.big, data.small }, data.n[1]);
   VCompare(data, u32x2.{ data.ubig, data.u[1] }, u32x2.{ data.u[1], data.ubig });
   VCompare(data, data.ubig, u32x2.{ data.ubig, data.u[1] });
   VCompare(data, u64x2.{ data.ulbig, 1 }, u64x2.{ 1, data.ulbig });
} @gputest

VectorComparisons_Bool :: (data: *TestData) {
   a := bool4.{ data.yes, data.no, data.yes, data.no };
   b := bool4.{ data.yes, data.yes, data.no, data.no };
   Out(data, VMask(a == b));          Out(data, VMask(a != b));
   Out(data, VMask(a.xyz == b.xyz));  Out(data, VMask(a.xy != b.xy));
   Out(data, VMask(a == data.no));    Out(data, VMask(data.yes != a));
   Out(data, VMask(a == false));      Out(data, VMask((a.xyz == b.xyz) != true));
} @gputest

// literals, values in memory, conditions, and a result that is stored in memory
VectorComparisons_Uses :: (data: *TestData) {
   using spirvIntrinsics;
   p := cast(*VS) data.memory;
   p.v = f32x3.{ data.f[1], data.f[2], data.f[3] };   // 0.5, 1, 1.5
   Out(data, VMask(p.v > 1));
   Out(data, VMask(1 > p.v));
   Out(data, VMask(p.v == f32x3.{ 0.5, 0, 1.5 }));
   Out(data, VMask(p.v.yz >= 1.5));
   Out(data, VMask(s32x3.{ data.i[1], data.i[2], data.i[3] } + 1 < 4));

   p.b = p.v != 1;
   Out(data, p.b.x);
   Out(data, p.b.y);
   Out(data, p.b.z);

   if any(p.v > 1)               Out(data, 1);
   if all(p.v > 1)               Out(data, 2);
   if all(p.v > 0) && !any(p.v > 2)  Out(data, 3);
   while all(p.v < 3)  { p.v += 1; Out(data, 4); }
   Out(data, ifx all(p.v == p.v) then 5 else 6);
} @gputest

// the left operand is evaluated first, and a scalar only once
VectorComparisons_EvaluationOrder :: (data: *TestData) {
   Out(data, VMask(VNext3(data) < VNext(data)));
   Out(data, VMask(VNext(data) >= VNext3(data)));
   Out(data, VMask(VNext3(data) == VNext3(data)));
} @gputest

// nan, infinity, -infinity and the biggest float in each component. the bits are only known at runtime
VectorComparisons_IsNanIsInf :: (data: *TestData) {
   using spirvIntrinsics;
   bits := cast(*u32) data.memory;
   bits[0] = 0x7fc0_0000 + data.u[0];
   bits[1] = 0x7f80_0000 + data.u[0];
   bits[2] = 0xff80_0000 + data.u[0];
   bits[3] = 0x7f7f_ffff + data.u[0];
   f := cast(*f32) data.memory;
   for i: 0..3 {
      v := f32x4.{ f[i], f[(i + 1) & 3], f[(i + 2) & 3], f[(i + 3) & 3] };
      Out(data, isnan(v.x));            Out(data, isinf(v.x));
      Out(data, VMask(isnan(v.xy)));    Out(data, VMask(isinf(v.xy)));
      Out(data, VMask(isnan(v.xyz)));   Out(data, VMask(isinf(v.xyz)));
      Out(data, VMask(isnan(v)));       Out(data, VMask(isinf(v)));
      Out(data, any(isnan(v.yz)));      Out(data, all(isinf(v.xy)));
   }
} @gputest
