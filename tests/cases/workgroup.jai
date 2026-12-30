// workgroup variables

#scope_file

fw1: s32; @workgroup
fw2: s32; @workgroup @hello
fwb: [4] bool; @workgroup
fws: FS; @workgroup
FS :: struct { b: bool; x: s32; v: bool3; }
FWP :: (p: *bool) { p.* = !p.*; }

#scope_export

Workgroup_F1 :: (data: *TestData) {
   fw1 = data.i[3];
   Out(data, fw1);
} @gputest

Workgroup_F2 :: (data: *TestData) {
   fw2 = data.i[3];
   Out(data, fw2);
} @compileerror @"fw2 has 2 notes, a variable that is @workgroup cant have another note"

Workgroup_F3 :: (data: *TestData) {
   x: s32;
   @workgroup x = data.i[3];
   Out(data, x);
} @gputest

Workgroup_F4 :: (data: *TestData) {
   x: s32;
   @hello x = data.i[3];
   Out(data, x);
} @gputest

Workgroup_F5 :: (data: *TestData) {
   fwb = .[false, false, false, false];
   fwb[data.i[2]] = data.yes;
   for fwb Out(data, it);
   a := fwb;
   Out(data, a[2]);
   a[1] = true;
   fwb = a;
   Out(data, fwb[1]);
   FWP(*fwb[3]);
   Out(data, fwb[3]);
} @compileerror @"only a Workgroup variable itself can be passed to a procedure, not a pointe"

Workgroup_F6 :: (data: *TestData) {
   fws.b = data.yes;
   fws.v = .{false, true, false};
   fws.x = 3;
   s := fws;
   Out(data, s.b);
   Out(data, s.v.y);
   Out(data, s.v.x);
   s.b = false;
   fws = s;
   Out(data, fws.b);
   p := cast(*FS) data.memory;
   p.* = fws;
   Out(data, p.v.y);
   fws = p.*;
   Out(data, fws.v.y);
} @gputest

// there are no draws in a compute shader
Workgroup_DrawIndex :: (data: *TestData) {
   Out(data, spirvIntrinsics.drawindex);
} @compileerror @"drawindex is not available in Compute shaders"
