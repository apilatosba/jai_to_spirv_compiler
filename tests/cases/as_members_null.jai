// pointers to #as members and null pointers in structs, arrays and views

#scope_file

CBase :: struct { a: s32; b: s32; }
CDer :: struct { pre: s32; #as using base: CBase; post: s32; }
CDD :: struct { pp: s32; #as using der: CDer; }
CF :: (p: *CBase) -> s32 { return p.a * 10 + p.b; }
CM :: (p: *CBase) -> s32 #expand { return p.a * 10 + p.b; }

CW :: struct { x: *CBase; }

CRet :: (p: *CDD) -> *CBase { return p; }

CW2 :: struct { k := 4; x: *CBase; }

CNo :: () -> *CBase, s32 { return null, 4; }

#scope_export

AsMembersNull_H1 :: (data: *TestData) {
   p := cast(*CDD) data.memory;
   p.pre = 1;
   p.a = 2;
   p.b = 3;
   p.post = 4;
   Out(data, CF(p));
   Out(data, CF(*p.der));
   Out(data, CM(p));
} @gputest

AsMembersNull_H2 :: (data: *TestData) {
   x: CDer;
   x.a = 2;
   x.b = 3;
   Out(data, CM(*x));
} @compileerror @"taking the address of something in Function storage class is not allowed in"

AsMembersNull_H3 :: (data: *TestData) {
   x: CDer;
   x.a = 2;
   x.b = 3;
   Out(data, CM(*x.base));
} @gputest

AsMembersNull_H4 :: (data: *TestData) {
   p := cast(*CDD) data.memory;
   p.a = 6;
   q: *CBase;
   q = p;
   Out(data, q.a);
   r := ifx data.yes then cast(*CBase) *p.base else q;
   Out(data, r.a);
   s: [2] *CBase;
   s[0] = p;
   Out(data, s[0].a);
} @gputest

AsMembersNull_H5 :: (data: *TestData) {
   p := cast(*CDD) data.memory;
   p.a = 6;
   w: CW;
   w.x = p;
   Out(data, w.x.a);
   w2 := CW.{ x = p };
   Out(data, w2.x.a);
} @gputest

AsMembersNull_H7 :: (data: *TestData) {
   p := cast(*CDD) data.memory;
   p.a = 6;
   Out(data, CRet(p).a);
} @gputest

AsMembersNull_H8 :: (data: *TestData) {
   x := 5;
   p := *x;
   Out(data, p.*);
} @compileerror @"taking the address of something in Function storage class is not allowed in"

AsMembersNull_H9 :: (data: *TestData) {
   pp := cast(**TestPair) *data.pairs;
   Out(data, pp.*[1].a);
} @gputest

AsMembersNull_H10 :: (data: *TestData) {
   p: *TestPair;
   Out(data, p == null);
} @gputest

AsMembersNull_H11 :: (data: *TestData) {
   w: CW;
   Out(data, w.x == null);
   w = CW.{};
   Out(data, w.x == null);
   w2: [2] CW;
   Out(data, w2[1].x == null);
} @gputest

AsMembersNull_H12 :: (data: *TestData) {
   p := *data.pairs[1];
   p = null;
   Out(data, p == null);
   w := CW.{ null };
   Out(data, w.x == null);
} @gputest

AsMembersNull_H13 :: (data: *TestData) {
   w: [3] *CBase;
   Out(data, w[1] == null);
} @gputest

AsMembersNull_H14 :: (data: *TestData) {
   w: CW2;
   Out(data, w.k);
   Out(data, w.x == null);
   v := CW2.{ k = 3 };
   Out(data, v.k);
   Out(data, v.x == null);
} @gputest

AsMembersNull_H15 :: (data: *TestData) {
   a, b := CNo();
   Out(data, a == null);
   Out(data, b);
} @gputest

AsMembersNull_H16 :: (data: *TestData) {
   v: [] s32;
   Out(data, v.count);
   Out(data, v.data == null);
} @gputest

AsMembersNull_H17 :: (data: *TestData) {
   a, b: s32 = 5;
   c, d := 6, 7;
   e, f: s32 = ---;
   Out(data, a);
   Out(data, b);
   Out(data, c);
   Out(data, d);
} @gputest

AsMembersNull_H18 :: (data: *TestData) {
   data.memory = null;
   Out(data, data.memory == null);
} @gputest

AsMembersNull_H19 :: (data: *TestData) {
   p := ifx data.yes then null else data.pairs;
   Out(data, p == null);
} @gputest
