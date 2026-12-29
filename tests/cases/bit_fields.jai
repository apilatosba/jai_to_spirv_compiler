// the bit functions: BitCount, BitReverse, FindMSB, FindLSB, BitFieldExtract, BitFieldInsert

#scope_file

using spirvIntrinsics;

// every field that fits in 32 bits with these offsets and counts, also the empty one and the whole integer
BExtract :: (data: *TestData, x: $T) {
   for o: 0..8  for c: 0..8 {
      if o + c <= 8  Out(data, BitFieldExtract(x, data.i[o] * 4, data.i[c] * 4));
   }
}

BInsert :: (data: *TestData, x: $T, value: T) {
   for o: 0..8  for c: 0..8 {
      if o + c <= 8  Out(data, BitFieldInsert(x, value, data.i[o] * 4, data.i[c] * 4));
   }
}

BAll :: (data: *TestData, x: $T) {
   Out(data, BitCount(x));
   Out(data, BitReverse(x));
   Out(data, FindMSB(x));
   Out(data, FindLSB(x));
}

#scope_export

// 0 and -1 are in these, FindMSB and FindLSB are -1 if there is no bit
BitFields_CountReverseFind :: (data: *TestData) {
   for data.i  BAll(data, it * 1000);
   for data.n  BAll(data, it);
   for data.u  BAll(data, it << 9);
   BAll(data, data.ubig);
   BAll(data, data.big);
   BAll(data, data.small);
   v := BitCount(u32x3.{ data.u[7], data.ubig, data.u[0] });
   w := FindMSB(s32x2.{ data.n[9], data.i[9] });
   Out(data, v.x); Out(data, v.y); Out(data, v.z);
   Out(data, w.x); Out(data, w.y);
} @gputest

BitFields_ExtractUnsigned :: (data: *TestData) {
   x := data.ubig / 3 * 2 + data.u[7]; // 0xAAAAAAB1
   BExtract(data, x);
} @gputest

// the highest bit of the field is the sign
BitFields_ExtractSigned :: (data: *TestData) {
   x := cast,no_check(s32) (cast(u32) 0x7A5C_96E1 + data.u[2]);
   BExtract(data, x);
   BExtract(data, data.small);
} @gputest

BitFields_Insert :: (data: *TestData) {
   u := cast(u32) 0x1234_5678 + data.u[1];
   s := data.n[3];
   BInsert(data, u, data.ubig);
   BInsert(data, s, data.i[6]);
} @gputest

// the offset and the count are the same for all of the components
BitFields_Vectors :: (data: *TestData) {
   s := s32x3.{ data.n[1], data.big, data.n[9] };
   u := u32x4.{ data.ubig, data.u[15], data.ubig / 5, data.u[9] };
   for data.i {
      a := BitFieldExtract(s, it, 7);
      b := BitFieldExtract(u, it, 7);
      c := BitFieldInsert(s, s32x3.{ it, -it, 99 }, it, 7);
      d := BitFieldInsert(u, u32x4.{ 1, 2, 3, 4 }, 3, it);
      Out(data, a.x); Out(data, a.y); Out(data, a.z);
      Out(data, b.x); Out(data, b.y); Out(data, b.z); Out(data, b.w);
      Out(data, c.x); Out(data, c.y); Out(data, c.z);
      Out(data, d.x); Out(data, d.y); Out(data, d.z); Out(data, d.w);
   }
} @gputest

// single bits, and constants
BitFields_Bits :: (data: *TestData) {
   for data.i  Out(data, BitFieldExtract(data.n[5], it, 1));
   for data.i  Out(data, BitFieldExtract(data.ubig - 5, it, 1));
   flags: u32 = data.u[0];
   flags = BitFieldInsert(flags, 5, 0, 3);
   flags = BitFieldInsert(flags, 1, 31, 1);
   Out(data, flags);
   Out(data, BitFieldExtract(flags, 0, 3));
   Out(data, BitFieldExtract(asint(flags), 31, 1));
} @gputest
