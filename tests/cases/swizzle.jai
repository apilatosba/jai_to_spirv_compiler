// v.xy, v.yzw... (the #overlay members of the vectors) and swizzle

#scope_file

SOut :: (data: *TestData, v: f32x2) { OutF(data, v.x); OutF(data, v.y); }
SOut :: (data: *TestData, v: f32x3) { OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); }
SOut :: (data: *TestData, v: f32x4) { OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); OutF(data, v.w); }
SVector :: (data: *TestData, i: s32) -> f32x4 { return f32x4.{ data.f[i], data.f[i + 1], data.f[i + 2], data.f[i + 3] }; }
SCount :: (data: *TestData, x: f32) -> f32 { data.count += 1; data.out[data.count] = data.count * 10 + cast(s64) x; return x; }
SIndex :: (data: *TestData, i: s32) -> s32 { data.count += 1; data.out[data.count] = 1000 + i; return i; }

SInner :: struct { a: f32; color: f32x4; flags: bool4; }
SOuter :: struct { before: s32; inner: [3] SInner; using position: f32x3; m: mat4; }
SDefault :: struct { a: f32x4 = .{ xy = .{ 1, 2 }, w = 4 }; b: f32x3 = .{ yz = .{ x = 5, y = 6 } }; }
SUnion :: struct { pad: s32; union { v: f32x4; u: [4] u32; } }
SBig :: struct { v: [4] f32x4; }

S_CONSTANT :: f32x4.{ 1, 2, 3, 4 };
S_OVERLAY_CONSTANT :: f32x4.{ yz = .{ 7, 8 }, w = 9 };
S_COMPONENTS :: "zx";

STakesPointer :: (v: *f32x2, x: f32) { v.x += x; v.y = v.x * 2; }
STakesVector :: (data: *TestData, v: f32x4) { SOut(data, v.yz); SOut(data, swizzle(v, "wx")); }
STakesBig :: (data: *TestData, big: SBig) { SOut(data, big.v[1].yzw); SOut(data, swizzle(big.v[2], "zyx")); OutF(data, big.v[3].yzw.yz.x); }
SMacro :: (v: *f32x2) #expand { v.y = 40; v.* = v.* + 1.0; swizzle(v, "yx", v.*); }

// the components can come from the constant parameter of the caller
SAdd :: (v: *$V, $components: string, value: $R) #expand { swizzle(v, components, swizzle(v.*, components) + value); }
SReverse :: (v: $V, $c: string) -> V { return swizzle(swizzle(v, c), "wzyx"); }

SShow :: (data: *TestData, v: $V) {
   T :: #run type_of(V.{}.x);
   #if T == {
      case f32;  OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); OutF(data, v.w);
      case f64;  OutD(data, v.x); OutD(data, v.y); OutD(data, v.z); OutD(data, v.w);
      case bool; Out(data, v.x);  Out(data, v.y);  Out(data, v.z);  Out(data, v.w);
      case;      Out(data, cast(s64) v.x); Out(data, cast(s64) v.y); Out(data, cast(s64) v.z); Out(data, cast,no_check(s64) v.w);
   }
}

SPadded :: struct (V: Type) { a: u8; v: V; b: u8; }

SAllAccesses :: (data: *TestData, start: $V, two: $V2) {
   v := start;
   v.yz = v.xy;                      SShow(data, v);
   v.xyz = v.yzw;                    SShow(data, v);
   v = start;
   swizzle(*v, "wy", two);           SShow(data, v);
   v = swizzle(v, "wzyx");           SShow(data, v);
   v = .{ xy = start.zw, zw = two }; SShow(data, v);
   p := cast(*V) data.memory;
   p.* = v;
   p.yzw = p.xyz;
   swizzle(p, "xw", p.yz);           SShow(data, p.*);
   SShow(data, swizzle(p.*, "yyxx"));
   q := *p.yz;
   q.y = start.y;                    SShow(data, p.*);
   s: SPadded(V);
   s.v = start;
   s.v.zw = s.v.xy;
   swizzle(*s.v, "zx", s.v.yz);      SShow(data, s.v);
   t := cast(*SPadded(V)) (data.memory + 256);
   t.* = s;
   t.v.xy = start.yz;                SShow(data, t.v);
}

// r, g, b, a are other names of x, y, z, w
SAllColorAccesses :: (data: *TestData, start: $V, two: $V2) {
   v := start;
   v.r = v.a; v.b = v.g;             SShow(data, v);
   v.gb = v.rg;                      SShow(data, v);
   v.rgb = v.gba;                    SShow(data, v);
   v = .{ r = start.b, a = two.g };  SShow(data, v);
   v = .{ gb = two, a = start.r };   SShow(data, v);
   p := cast(*V) data.memory;
   p.* = start;
   p.ba = two;
   p.g = p.a;
   p.gba = p.rgb;                    SShow(data, p.*);
   q := *p.b;
   q.* = start.r;                    SShow(data, p.*);
   v.x = start.rgb.gb.g;
   v.rgb.gb.r = start.x;             SShow(data, v);
}

SAlpha :: (color: f32x4) -> f32 { return color.a; }
STakesFloat :: (x: *f32) { x.* = x.* * 2; }
S_COLOR_CONSTANT :: f32x4.{ r = 1, g = 2, a = 4 };
S_MIXED_CONSTANT :: f32x4.{ rgb = .{ r = 3, b = 5 }, w = 6 };
SColorDefault :: struct { tint: f32x4 = .{ g = 2, a = 1 }; using color: f32x3; }

swizzle :: spirvIntrinsics.swizzle;

#scope_export

sharedVector: f32x4; @workgroup

Swizzle_Read :: (data: *TestData) {
   v := SVector(data, 1);
   SOut(data, v.xy);  SOut(data, v.yz);  SOut(data, v.zw);
   SOut(data, v.xyz); SOut(data, v.yzw);
   SOut(data, v.yzw.yz); SOut(data, v.xyz.xy);
   OutF(data, v.yzw.z); OutF(data, v.yzw.yz.x); OutF(data, v.zw.y);
   w := v.xyz;
   SOut(data, w.xy); SOut(data, w.yz);
   SOut(data, v.xy + v.zw * 2.0 - w.yz);
   SOut(data, SVector(data, 3).yzw);
   SOut(data, SVector(data, 3).yzw.xy);
   OutF(data, SVector(data, 3).zw.y);
   SOut(data, (v * 2.0).zw);
   SOut(data, S_CONSTANT.yzw);
} @gputest

Swizzle_Write :: (data: *TestData) {
   v := SVector(data, 1);
   v.xy = f32x2.{ data.f[9], data.f[10] };  SOut(data, v);
   v.yzw = SVector(data, 5).xyz;            SOut(data, v);
   v.yzw.yz = .{ 7, 8 };                    SOut(data, v);
   v.yzw.y = 99;                            SOut(data, v);
   v.xyz = v.yzw;                           SOut(data, v);
   v.yzw = v.xyz;                           SOut(data, v);
} @gputest

Swizzle_Compound :: (data: *TestData) {
   v := SVector(data, 1);
   v.xy += v.zw;          SOut(data, v);
   v.yzw *= 2;            SOut(data, v);
   v.yz -= f32x2.{ 1, 2 };SOut(data, v);
   v.xyz.yz /= v.xy;      SOut(data, v);
   i := s32x4.{ data.i[5], data.i[6], data.i[7], data.i[8] };
   i.xy |= 8; i.zw ^= i.xy; i.yz *= 3;
   Out(data, i.x); Out(data, i.y); Out(data, i.z); Out(data, i.w);
} @gputest

// in a buffer only the named components are written
Swizzle_Buffer :: (data: *TestData) {
   o := cast(*SOuter) data.memory;
   n := data.i[1];
   o.inner[n].color = SVector(data, 1);
   o.inner[n].color.yz = o.inner[n].color.zw;
   o.inner[n + 1].color.zw = .{ 5, 6 };
   o.inner[n + 1].color.xyz.xy += 3;
   o.position.yz = o.inner[n].color.xy;
   o.m[n].yzw = o.inner[n].color.xyz;
   o.m[n + 1] = SVector(data, 4);
   swizzle(*o.m[n + 1], "wy", o.m[n].yz);
   SOut(data, o.m[n + 1].xyz);
   swizzle(*o.inner[0].color, "wx", .{ 1, 2 });
   swizzle(*o.inner[0].color.yzw, "yx", o.inner[n].color.xy);
   p := *o.inner[n].color;
   p.xy = p.yz;
   swizzle(p, "zw", p.xy * 2);
   v := cast(*f32x4) (data.memory + 512);
   v[n].zw = .{ 3, 4 };
   (v + n + 1).*.xy = swizzle(v[n], "wz");
} @gputest

// a pointer to a part of a vector in a buffer is a pointer like any other
Swizzle_BufferPointer :: (data: *TestData) {
   v := cast(*f32x4) data.memory;
   v.* = SVector(data, 2);
   p := *v.yz;
   p.x = 50;
   p.* += f32x2.{ 1, 2 };
   SOut(data, p.*);
   q := *v.yzw;
   q.yz = q.xy;
   r := *q.yz;
   r.y *= 3;
   SMacro(*v.xy);
   SOut(data, v.*);
} @gputest

Swizzle_LocalPointer :: (data: *TestData) {
   v := SVector(data, 2);
   STakesPointer(*v.yz, 3);  SOut(data, v);
   STakesPointer(*v.yzw.yz, 5);  SOut(data, v);
   SMacro(*v.zw);            SOut(data, v);
   s: SInner;
   STakesPointer(*s.color.zw, 7); SOut(data, s.color);
} @gputest

Swizzle_Struct :: (data: *TestData) {
   s: SOuter;
   n := data.i[2];
   s.inner[n].color = SVector(data, 1);
   s.inner[n].color.xy = s.inner[n].color.zw;
   s.inner[n].color.yzw.yz *= 10;
   SOut(data, s.inner[n].color);
   s.inner[n].flags.yz = .{ true, data.yes };
   Out(data, s.inner[n].flags.x); Out(data, s.inner[n].flags.y); Out(data, s.inner[n].flags.z); Out(data, s.inner[n].flags.w);
   s.xy = .{ 3, 4 };         // s.position.xy
   s.yz += s.xy;
   SOut(data, s.position);
   { using s.inner[n]; color.zw = .{ 1, 2 }; SOut(data, color.yzw); }
   { using s; yz = xy; SOut(data, position); }
   v := SVector(data, 1);
   { using v; xy = zw; x += 1; SOut(data, yzw); }
   SOut(data, v);
   array := f32x4.[S_CONSTANT, SVector(data, 7)];
   for array { SOut(data, it.yz); }
   for * array { it.xyz = it.yzw; swizzle(it, "wx", it.zw); }
   SOut(data, array[0]); SOut(data, array[1]);
} @gputest

Swizzle_Parameters :: (data: *TestData) {
   STakesVector(data, SVector(data, 1));
   big: SBig;
   for * big.v  it.* = SVector(data, cast(s32) it_index * 2);
   STakesBig(data, big);
} @gputest

Swizzle_Union :: (data: *TestData) {
   s: SUnion;
   s.v = SVector(data, 1);
   s.v.xy = s.v.zw;
   s.v.yzw.y += 1;
   SOut(data, s.v); SOut(data, s.v.yzw.yz); SOut(data, swizzle(s.v, "wx"));
   swizzle(*s.v, "xw", s.v.yz);
   SOut(data, s.v);
   b := cast(*SUnion) data.memory;
   b.v.yz = s.v.zw;
   swizzle(*b.v, "wx", .{ 1, 2 });
   Out(data, b.u[3]);
} @gputest

Swizzle_Workgroup :: (data: *TestData) {
   sharedVector = SVector(data, 1);
   sharedVector.xy = sharedVector.zw;
   sharedVector.yzw.yz += 1;
   swizzle(*sharedVector, "wx", sharedVector.xy);
   SOut(data, sharedVector); SOut(data, sharedVector.yzw);
} @gputest

Swizzle_Intrinsic :: (data: *TestData) {
   v := SVector(data, 1);
   SOut(data, swizzle(v, "xxx")); SOut(data, swizzle(v, "wzyx")); SOut(data, swizzle(v, "xz")); SOut(data, swizzle(v.yzw, "zxzx"));
   SOut(data, swizzle(v.xy, "yx")); SOut(data, swizzle(v, S_COMPONENTS)); SOut(data, swizzle(SVector(data, 4), "ww"));
   SOut(data, swizzle(v, "wzy").yz); SOut(data, swizzle(S_CONSTANT, "wx")); SOut(data, swizzle(swizzle(v, "wzyx"), "xw"));
   c := SVector(data, 5);
   c.xyz = swizzle(v, "xxx");              SOut(data, c);
   swizzle(*c, "xz", v.zw * 2.0);          SOut(data, c);
   swizzle(*c, "zx", swizzle(c, "xz"));    SOut(data, c);
   swizzle(*c, "wzyx", c);                 SOut(data, c);
   swizzle(*c, "yx", c.xy);                SOut(data, c);
   swizzle(*c.yzw, "zx", .{ 5, 6 });       SOut(data, c);
   swizzle(*c, S_COMPONENTS, f32x2.{ 1, data.f[3] }); SOut(data, c);
   swizzle(*c, "xz", swizzle(c, "xz") + 1); SOut(data, c);
   swizzle(components = "xz", v = *c, value = .{ 8, 9 }); SOut(data, c);
   SAdd(*c, "zx", v.zw);                   SOut(data, c);
   SOut(data, SReverse(c, "yxwz"));
   m: mat4;
   m[1] = v; m[1].yz = v.xy; swizzle(*m[2], "wy", v.xy); m[3].xyz = m[1].yzw;
   for 0..3 SOut(data, m[it]);
} @gputest

Swizzle_Literal :: (data: *TestData) {
   uv := f32x2.{ data.f[3], data.f[4] };
   a := f32x4.{ xy = uv * 2.0, w = 1 };                      SOut(data, a);
   a = .{ xy = .{ 1, 2 }, z = 3, w = 4 };                    SOut(data, a);
   a = .{ zw = uv, x = data.f[1] };                          SOut(data, a);
   a = .{ xyz = f32x3.{ yz = uv }, w = 1 };                  SOut(data, a);
   a = .{ x = 5, xy = .{ 1, 2 } };                           SOut(data, a); // the last one wins
   a = .{ xy = uv, x = 5 };                                  SOut(data, a);
   a = .{ z = data.f[5], xyz = .{ xy = .{ 1, 2 } } };         SOut(data, a);
   a = .{ xyz = .{ xy = .{ 3, 4 }, z = 5 }, w = 6 };         SOut(data, a);
   SOut(data, S_OVERLAY_CONSTANT); OutF(data, S_OVERLAY_CONSTANT.z); SOut(data, S_OVERLAY_CONSTANT.zw);
   d: SDefault;                                              SOut(data, d.a); SOut(data, d.b);
   array := f32x3.[f32x3.{ xy = uv }, .{ yz = .{ 1, 2 } }];       SOut(data, array[0]); SOut(data, array[1]);
   s := SInner.{ color = f32x4.{ yzw = .{ 1, 2, 3 }, x = data.f[7] }, flags = bool4.{ zw = bool2.{ true, data.yes } } };
   SOut(data, s.color); Out(data, s.flags.y); Out(data, s.flags.z); Out(data, s.flags.w);
} @gputest

// everything is evaluated once, in the order it is written
Swizzle_Order :: (data: *TestData) {
   a := f32x4.{ zw = f32x2.{ SCount(data, 1), SCount(data, 2) }, xy = f32x2.{ SCount(data, 3), SCount(data, 4) } };
   SOut(data, a);
   array: [4] f32x4;
   array[SIndex(data, 1)].yz = .{ SCount(data, 5), SCount(data, 6) };
   array[2].yz += SCount(data, 7); // not array[SIndex()]: for the += of a vector the cpu evaluates the left side twice (it is a = a + b), we do it once
   swizzle(*array[SIndex(data, 3)], "wy", f32x2.{ SCount(data, 8), SCount(data, 9) });
   SOut(data, swizzle(array[SIndex(data, 3)], "wy"));
   for array SOut(data, it);
   a.xy, a.zw = a.zw, a.xy;
   SOut(data, a);
} @gputest

// all the component types: read, write and swizzle in a local, in a buffer and in a struct
Swizzle_Type_u8 :: (data: *TestData) { SAllAccesses(data, u8x4.{ cast(u8) data.i[1], cast(u8) data.i[2], cast(u8) data.i[3], cast(u8) data.i[4] }, u8x2.{ cast(u8) data.i[5], cast(u8) data.i[6] }); } @gputest
Swizzle_ColorType_u8 :: (data: *TestData) { SAllColorAccesses(data, u8x4.{ cast(u8) data.i[1], cast(u8) data.i[2], cast(u8) data.i[3], cast(u8) data.i[4] }, u8x2.{ cast(u8) data.i[5], cast(u8) data.i[6] }); } @gputest
Swizzle_Type_s8 :: (data: *TestData) { SAllAccesses(data, s8x4.{ cast(s8) data.i[1], cast(s8) data.i[2], cast(s8) data.i[3], cast(s8) data.i[4] }, s8x2.{ cast(s8) data.i[5], cast(s8) data.i[6] }); } @gputest
Swizzle_ColorType_s8 :: (data: *TestData) { SAllColorAccesses(data, s8x4.{ cast(s8) data.i[1], cast(s8) data.i[2], cast(s8) data.i[3], cast(s8) data.i[4] }, s8x2.{ cast(s8) data.i[5], cast(s8) data.i[6] }); } @gputest
Swizzle_Type_u16 :: (data: *TestData) { SAllAccesses(data, u16x4.{ cast(u16) data.i[1], cast(u16) data.i[2], cast(u16) data.i[3], cast(u16) data.i[4] }, u16x2.{ cast(u16) data.i[5], cast(u16) data.i[6] }); } @gputest
Swizzle_ColorType_u16 :: (data: *TestData) { SAllColorAccesses(data, u16x4.{ cast(u16) data.i[1], cast(u16) data.i[2], cast(u16) data.i[3], cast(u16) data.i[4] }, u16x2.{ cast(u16) data.i[5], cast(u16) data.i[6] }); } @gputest
Swizzle_Type_s16 :: (data: *TestData) { SAllAccesses(data, s16x4.{ cast(s16) data.i[1], cast(s16) data.i[2], cast(s16) data.i[3], cast(s16) data.i[4] }, s16x2.{ cast(s16) data.i[5], cast(s16) data.i[6] }); } @gputest
Swizzle_ColorType_s16 :: (data: *TestData) { SAllColorAccesses(data, s16x4.{ cast(s16) data.i[1], cast(s16) data.i[2], cast(s16) data.i[3], cast(s16) data.i[4] }, s16x2.{ cast(s16) data.i[5], cast(s16) data.i[6] }); } @gputest
Swizzle_Type_u32 :: (data: *TestData) { SAllAccesses(data, u32x4.{ cast(u32) data.i[1], cast(u32) data.i[2], cast(u32) data.i[3], cast(u32) data.i[4] }, u32x2.{ cast(u32) data.i[5], cast(u32) data.i[6] }); } @gputest
Swizzle_ColorType_u32 :: (data: *TestData) { SAllColorAccesses(data, u32x4.{ cast(u32) data.i[1], cast(u32) data.i[2], cast(u32) data.i[3], cast(u32) data.i[4] }, u32x2.{ cast(u32) data.i[5], cast(u32) data.i[6] }); } @gputest
Swizzle_Type_s32 :: (data: *TestData) { SAllAccesses(data, s32x4.{ cast(s32) data.i[1], cast(s32) data.i[2], cast(s32) data.i[3], cast(s32) data.i[4] }, s32x2.{ cast(s32) data.i[5], cast(s32) data.i[6] }); } @gputest
Swizzle_ColorType_s32 :: (data: *TestData) { SAllColorAccesses(data, s32x4.{ cast(s32) data.i[1], cast(s32) data.i[2], cast(s32) data.i[3], cast(s32) data.i[4] }, s32x2.{ cast(s32) data.i[5], cast(s32) data.i[6] }); } @gputest
Swizzle_Type_u64 :: (data: *TestData) { SAllAccesses(data, u64x4.{ cast(u64) data.i[1], cast(u64) data.i[2], cast(u64) data.i[3], cast(u64) data.i[4] }, u64x2.{ cast(u64) data.i[5], cast(u64) data.i[6] }); } @gputest
Swizzle_ColorType_u64 :: (data: *TestData) { SAllColorAccesses(data, u64x4.{ cast(u64) data.i[1], cast(u64) data.i[2], cast(u64) data.i[3], cast(u64) data.i[4] }, u64x2.{ cast(u64) data.i[5], cast(u64) data.i[6] }); } @gputest
Swizzle_Type_s64 :: (data: *TestData) { SAllAccesses(data, s64x4.{ cast(s64) data.i[1], cast(s64) data.i[2], cast(s64) data.i[3], cast(s64) data.i[4] }, s64x2.{ cast(s64) data.i[5], cast(s64) data.i[6] }); } @gputest
Swizzle_ColorType_s64 :: (data: *TestData) { SAllColorAccesses(data, s64x4.{ cast(s64) data.i[1], cast(s64) data.i[2], cast(s64) data.i[3], cast(s64) data.i[4] }, s64x2.{ cast(s64) data.i[5], cast(s64) data.i[6] }); } @gputest
Swizzle_Type_f32 :: (data: *TestData) { SAllAccesses(data, f32x4.{ cast(f32) data.i[1], cast(f32) data.i[2], cast(f32) data.i[3], cast(f32) data.i[4] }, f32x2.{ cast(f32) data.i[5], cast(f32) data.i[6] }); } @gputest
Swizzle_ColorType_f32 :: (data: *TestData) { SAllColorAccesses(data, f32x4.{ cast(f32) data.i[1], cast(f32) data.i[2], cast(f32) data.i[3], cast(f32) data.i[4] }, f32x2.{ cast(f32) data.i[5], cast(f32) data.i[6] }); } @gputest
Swizzle_Type_f64 :: (data: *TestData) { SAllAccesses(data, f64x4.{ cast(f64) data.i[1], cast(f64) data.i[2], cast(f64) data.i[3], cast(f64) data.i[4] }, f64x2.{ cast(f64) data.i[5], cast(f64) data.i[6] }); } @gputest
Swizzle_ColorType_f64 :: (data: *TestData) { SAllColorAccesses(data, f64x4.{ cast(f64) data.i[1], cast(f64) data.i[2], cast(f64) data.i[3], cast(f64) data.i[4] }, f64x2.{ cast(f64) data.i[5], cast(f64) data.i[6] }); } @gputest
Swizzle_Type_bool :: (data: *TestData) { SAllAccesses(data, bool4.{ data.yes, data.no, data.no, data.yes }, bool2.{ data.no, data.yes }); } @gputest
Swizzle_ColorType_bool :: (data: *TestData) { SAllColorAccesses(data, bool4.{ data.yes, data.no, data.no, data.yes }, bool2.{ data.no, data.yes }); } @gputest

Swizzle_ColorMembers :: (data: *TestData) {
   v := SVector(data, 1);
   OutF(data, v.r); OutF(data, v.g); OutF(data, v.b); OutF(data, v.a);
   SOut(data, v.rg); SOut(data, v.gb); SOut(data, v.ba); SOut(data, v.rgb); SOut(data, v.gba);
   v.a = 1;            SOut(data, v);
   v.r += 5;           SOut(data, v);
   v.rgb *= 2;         SOut(data, v);
   v.gb += v.rg;       SOut(data, v);
   v.rg, v.ba = v.ba, v.rg; SOut(data, v);
   STakesFloat(*v.g);  SOut(data, v);
   STakesPointer(*v.ba, 3); SOut(data, v);

   // of a value: a parameter, a returned vector, a constant
   OutF(data, SAlpha(v)); OutF(data, SVector(data, 2).b); SOut(data, SVector(data, 2).gba);
   OutF(data, S_CONSTANT.a);
   SOut(data, S_COLOR_CONSTANT); SOut(data, S_MIXED_CONSTANT);

   // two names of one component: the last one wins, both are evaluated
   SOut(data, f32x4.{ x = SCount(data, 1), r = SCount(data, 2), a = SCount(data, 3), w = SCount(data, 4) });
   SOut(data, f32x4.{ r = 1, x = 2, g = 3 });

   s: SColorDefault;
   SOut(data, s.tint);
   s.color = v.gba;
   s.g = 9; s.rg += 1; OutF(data, s.b); SOut(data, s.color);
   { using s; r = 7; gb = rg; SOut(data, color); }

   // in this block a is v.a
   a := 100.0;
   { using v; a += 1; OutF(data, a); }
   OutF(data, a); SOut(data, v);

   u: SUnion;
   u.v = v;
   u.v.b = 3; u.v.rg = v.ba; SOut(data, u.v); Out(data, u.u[2]);

   array: [3] f32x4;
   array[SIndex(data, 1)].g = 5;
   array[SIndex(data, 2)].rgb = v.gba;
   for array SOut(data, it);

   colors := cast(*f32x4) data.memory;
   for 0..2  colors[it] = SVector(data, xx it);
   colors[1].a = colors[2].r;
   colors[2].gba += 1;
   alpha := *colors[0].a;
   alpha.* += 20;
   part := *colors[0].rg;
   part.g = 30;
   for 0..2  SOut(data, colors[it]);
} @gputest

// rgba in the string of swizzle
Swizzle_ColorNames :: (data: *TestData) {
   v := SVector(data, 1);
   SOut(data, swizzle(v, "rg")); SOut(data, swizzle(v, "bgr")); SOut(data, swizzle(v, "abgr")); SOut(data, swizzle(v, "aaaa"));
   SOut(data, swizzle(v.xyz, "br"));
   SOut(data, swizzle(swizzle(v, "bgra"), "zyx"));
   swizzle(*v, "rb", f32x2.{ 50, 51 });      SOut(data, v);
   swizzle(*v, "bgra", v);                   SOut(data, v);
   SAdd(*v, "ga", f32x2.{ 1, 2 });           SOut(data, v);
   p := cast(*f32x4) data.memory;
   p.* = v;
   swizzle(p, "abg", swizzle(p.*, "rgb"));   SOut(data, p.*);
} @gputest

// a wrong swizzle ("xq", "xg", the "xx" of a write, a value of the wrong size) is an error of jai itself (see SwizzleIsAllowed), it cant be a @compileerror case: it would end the compilation of all the cases

Swizzle_LocalAddress :: (data: *TestData) {
   v := f32x4.{ 1, 2, 3, 4 };
   p := *v.xy;
   p.x = 5;
   OutF(data, v.x);
} @compileerror @"is not allowed in spirv"
