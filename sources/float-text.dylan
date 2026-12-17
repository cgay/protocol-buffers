Module: protocol-buffers-impl
Synopsis: Exact conversion between decimal text and IEEE 754 doubles.

// The .proto parser needs to turn float literals into doubles exactly as
// protoc does (correctly rounded), and to print doubles the way protoc's
// SimpleDtoa does (%.15g, or %.17g if that doesn't round-trip). Both are
// done here with exact integer arithmetic rather than relying on the
// platform's string<->float conversions.
//
// Open Dylan's generic-arithmetic integers are limited to 128 bits, and
// these conversions need numbers up to about 10^340 * 2^1100, so this file
// has its own small arbitrary-precision natural number type.

//
// Natural numbers: little-endian vectors of 28-bit limbs, without leading
// (high) zero limbs. Zero is the empty vector.
//

define constant <nat> = <simple-object-vector>;
define constant $limb-bits = 28;
define constant $limb-base = ash(1, $limb-bits);
define constant $limb-mask = $limb-base - 1;
define constant $nat-zero :: <nat> = #[];

define function nat-trim (v :: <nat>) => (v :: <nat>)
  let n = v.size;
  while (n > 0 & v[n - 1] == 0) n := n - 1 end;
  iff(n == v.size, v, copy-seq(v, end: n))
end function;

// `n` must be a non-negative <integer> or <big-int>.
define function int->nat (n) => (v :: <nat>)
  let limbs = make(<vector*>);
  iterate loop (n = n)
    if (n > 0)
      add!(limbs, as(<int>, big-logand(n, $limb-mask)));
      loop(big-ash(n, - $limb-bits));
    end;
  end;
  as(<nat>, limbs)
end function;

// Only for values that fit in a fixnum.
define function nat->int (v :: <nat>) => (n :: <int>)
  let n = 0;
  for (i from v.size - 1 to 0 by -1)
    n := ash(n, $limb-bits) + v[i];
  end;
  n
end function;

define function nat-zero? (v :: <nat>) => (_ :: <bool>)
  v.size == 0
end function;

define function nat-bit-length (v :: <nat>) => (bits :: <int>)
  if (v.size == 0)
    0
  else
    let top = v[v.size - 1];
    let bits = 0;
    while (top > 0) top := ash(top, -1); bits := bits + 1 end;
    (v.size - 1) * $limb-bits + bits
  end
end function;

// -1, 0 or 1 as a is less than, equal to or greater than b.
define function nat-compare (a :: <nat>, b :: <nat>) => (order :: <int>)
  if (a.size ~== b.size)
    iff(a.size < b.size, -1, 1)
  else
    block (return)
      for (i from a.size - 1 to 0 by -1)
        if (a[i] ~== b[i])
          return(iff(a[i] < b[i], -1, 1))
        end;
      end;
      0
    end
  end
end function;

// a - b, where a >= b.
define function nat-sub (a :: <nat>, b :: <nat>) => (difference :: <nat>)
  let result = make(<nat>, size: a.size, fill: 0);
  let borrow = 0;
  for (i from 0 below a.size)
    let d = a[i] - element(b, i, default: 0) - borrow;
    if (d < 0)
      result[i] := d + $limb-base;
      borrow := 1;
    else
      result[i] := d;
      borrow := 0;
    end;
  end;
  nat-trim(result)
end function;

// a * s + addend, where 0 <= s, addend < 2^28.
define function nat-mul-small
    (a :: <nat>, s :: <int>, #key addend :: <int> = 0) => (product :: <nat>)
  let result = make(<nat>, size: a.size + 1, fill: 0);
  let carry = addend;
  for (i from 0 below a.size)
    let p = a[i] * s + carry;
    result[i] := logand(p, $limb-mask);
    carry := ash(p, - $limb-bits);
  end;
  result[a.size] := carry;
  nat-trim(result)
end function;

define function nat-mul (a :: <nat>, b :: <nat>) => (product :: <nat>)
  let result = make(<nat>, size: a.size + b.size + 1, fill: 0);
  for (i from 0 below a.size)
    let carry = 0;
    let ai = a[i];
    for (j from 0 below b.size)
      let t = result[i + j] + ai * b[j] + carry;
      result[i + j] := logand(t, $limb-mask);
      carry := ash(t, - $limb-bits);
    end;
    let k = i + b.size;
    while (carry > 0)
      let t = result[k] + carry;
      result[k] := logand(t, $limb-mask);
      carry := ash(t, - $limb-bits);
      k := k + 1;
    end;
  end;
  nat-trim(result)
end function;

define function nat-shift-left (a :: <nat>, bits :: <int>) => (shifted :: <nat>)
  if (nat-zero?(a) | bits == 0)
    a
  else
    let limbs = floor/(bits, $limb-bits);
    let bits = bits - limbs * $limb-bits;
    let result = make(<nat>, size: a.size + limbs + 1, fill: 0);
    let carry = 0;
    for (i from 0 below a.size)
      let t = ash(a[i], bits) + carry;
      result[i + limbs] := logand(t, $limb-mask);
      carry := ash(t, - $limb-bits);
    end;
    result[a.size + limbs] := carry;
    nat-trim(result)
  end
end function;

define constant $powers-of-ten :: <vector*> = make(<vector*>);

// 10^n, cached.
define function nat-power-of-ten (n :: <int>) => (power :: <nat>)
  if ($powers-of-ten.size == 0)
    add!($powers-of-ten, int->nat(1));
  end;
  while ($powers-of-ten.size <= n)
    add!($powers-of-ten, nat-mul-small($powers-of-ten[$powers-of-ten.size - 1], 10));
  end;
  $powers-of-ten[n]
end function;

// Return floor(a / b) and a mod b, where the quotient is known to be less
// than 2^61.
define function nat-divide
    (a :: <nat>, b :: <nat>) => (quotient :: <int>, remainder :: <nat>)
  if (nat-compare(a, b) < 0)
    values(0, a)
  else
    let shift = nat-bit-length(a) - nat-bit-length(b);
    let q = 0;
    let r = a;
    for (i from shift to 0 by -1)
      let shifted = nat-shift-left(b, i);
      if (nat-compare(r, shifted) >= 0)
        r := nat-sub(r, shifted);
        q := q + ash(1, i);
      end;
    end;
    values(q, r)
  end
end function;

// Round num/den to the nearest integer, ties to even. The result must fit
// in a fixnum.
define function nat-round-divide (num :: <nat>, den :: <nat>) => (q :: <int>)
  let (q, r) = nat-divide(num, den);
  let order = nat-compare(nat-shift-left(r, 1), den);
  if (order > 0 | (order == 0 & odd?(q)))
    q + 1
  else
    q
  end
end function;

//
// Doubles
//

define constant $double-infinity :: <double-float> = 1.0d0 / 0.0d0;


// Return q * 2^e as a double, where 0 <= q <= 2^53 and the result is
// exactly representable, or overflows to infinity. Builds the bits directly,
// since Open Dylan traps on floating point underflow.
define function make-double (q :: <int>, e :: <int>) => (d :: <double-float>)
  if (q == ash(1, 53))
    q := ash(1, 52);
    e := e + 1;
  end;
  if (q == 0)
    0.0d0
  elseif (q < ash(1, 52))
    // Subnormal: e must be -1074.
    encode-double-float(as(<machine-word>, logand(q, #xFFFFFFFF)),
                        as(<machine-word>, ash(q, -32)))
  else
    let biased = e + 1075;
    if (biased >= #x7FF)
      $double-infinity
    else
      let fraction = q - ash(1, 52);
      encode-double-float(as(<machine-word>, logand(fraction, #xFFFFFFFF)),
                          as(<machine-word>,
                             logior(ash(biased, 20), ash(fraction, -32))))
    end
  end
end function;


// Return num/den, both positive, correctly rounded to the nearest double
// (ties to even).
define function ratio-to-double
    (num :: <nat>, den :: <nat>) => (d :: <double-float>)
  // With q = floor(num * 2^k / den), the value is about q * 2^-k. Choose k
  // so that 2^52 <= q < 2^53.
  local method quotient (k) => (q :: <int>)
          if (k >= 0)
            nat-divide(nat-shift-left(num, k), den)
          else
            nat-divide(num, nat-shift-left(den, -k))
          end
        end;
  let k = 53 - (nat-bit-length(num) - nat-bit-length(den));
  let q = quotient(k);
  while (q >= ash(1, 53))
    k := k - 1;
    q := quotient(k);
  end;
  while (q < ash(1, 52))
    k := k + 1;
    q := quotient(k);
  end;
  // The value's binary exponent is 52 - k.
  if (52 - k > 1023)
    $double-infinity
  else
    if (52 - k < -1022)
      k := 1074;   // Subnormal: fewer mantissa bits are available.
    end;
    let q = if (k >= 0)
              nat-round-divide(nat-shift-left(num, k), den)
            else
              nat-round-divide(num, nat-shift-left(den, -k))
            end;
    make-double(q, -k)
  end
end function;

// Return the double nearest to (-1)^negative? * m * 10^e10, where m is a
// non-negative integer or <nat>.
define function decimal-to-double
    (negative? :: <bool>, m, e10 :: <int>) => (d :: <double-float>)
  let m :: <nat> = iff(instance?(m, <nat>), m, int->nat(m));
  let digits-estimate = nat-bit-length(m) * 0.30103;
  let magnitude
    = case
        nat-zero?(m) =>
          0.0d0;
        // Far outside the double range; avoid computing huge powers of ten.
        e10 + digits-estimate > 330 =>
          $double-infinity;
        e10 + digits-estimate < -400 =>
          0.0d0;
        e10 >= 0 =>
          ratio-to-double(nat-mul(m, nat-power-of-ten(e10)), int->nat(1));
        otherwise =>
          ratio-to-double(m, nat-power-of-ten(-e10));
      end;
  if (negative?) negative(magnitude) else magnitude end
end function;

// Parse the text of a decimal float or integer literal, without sign, such as
// "1", "1.5", ".5", "1e10", "2.5E-3", optionally followed by "f" or "F".
// Signals <protocol-buffer-error> for anything else.
define function decimal-text-to-double
    (text :: <string>, #key negative? :: <bool>) => (d :: <double-float>)
  let m = $nat-zero;
  let e10 = 0;
  let i = 0;
  let len = text.size;
  let digits = 0;
  local method digit-at (i) => (d :: false-or(<int>))
          i < len & decimal-digit?(text[i]) & (as(<int>, text[i]) - as(<int>, '0'))
        end;
  while (digit-at(i))
    m := nat-mul-small(m, 10, addend: digit-at(i));
    i := i + 1;
    digits := digits + 1;
  end;
  if (i < len & text[i] == '.')
    i := i + 1;
    while (digit-at(i))
      m := nat-mul-small(m, 10, addend: digit-at(i));
      e10 := e10 - 1;
      i := i + 1;
      digits := digits + 1;
    end;
  end;
  if (digits == 0)
    pb-error("invalid float literal: %=", text);
  end;
  if (i < len & (text[i] == 'e' | text[i] == 'E'))
    i := i + 1;
    let exp-negative? = #f;
    if (i < len & (text[i] == '+' | text[i] == '-'))
      exp-negative? := text[i] == '-';
      i := i + 1;
    end;
    let exp = 0;
    let exp-digits = 0;
    while (digit-at(i))
      // Clamp silly exponents; the result is 0 or infinity anyway.
      exp := min(exp * 10 + digit-at(i), 100000);
      i := i + 1;
      exp-digits := exp-digits + 1;
    end;
    if (exp-digits == 0)
      pb-error("invalid float literal: %=", text);
    end;
    e10 := e10 + iff(exp-negative?, -exp, exp);
  end;
  if (i < len & (text[i] == 'f' | text[i] == 'F'))
    i := i + 1;
  end;
  if (i < len)
    pb-error("invalid float literal: %=", text);
  end;
  decimal-to-double(negative?, m, e10)
end function;

// Split a finite double into (negative?, mantissa, exponent) such that its
// value is (-1)^negative? * mantissa * 2^exponent.
define function decompose-double
    (d :: <double-float>)
 => (negative? :: <bool>, mantissa :: <int>, exponent :: <int>)
  let (low, high) = decode-double-float(d);
  let low = logand(as(<int>, low), #xFFFFFFFF);
  let high = logand(as(<int>, high), #xFFFFFFFF);
  let negative? = logbit?(31, high);
  let biased = logand(ash(high, -20), #x7FF);
  let fraction = ash(logand(high, #xFFFFF), 32) + low;
  if (biased == 0)
    values(negative?, fraction, -1074)
  else
    values(negative?, fraction + ash(1, 52), biased - 1075)
  end
end function;

define function float-nan? (d :: <float>) => (_ :: <bool>)
  d ~= d
end function;

// Format `d` as C's printf("%.<precision>g") does, for precision <= 17.
define function format-double-g
    (d :: <double-float>, precision :: <int>) => (text :: <string>)
  case
    float-nan?(d) =>
      "nan";
    d = $double-infinity =>
      "inf";
    d = negative($double-infinity) =>
      "-inf";
    otherwise =>
      let (negative?, mantissa, exponent) = decompose-double(d);
      let sign = iff(negative?, "-", "");
      if (mantissa == 0)
        concat(sign, "0")
      else
        // value = num / den exactly.
        let (num, den) = if (exponent >= 0)
                           values(nat-shift-left(int->nat(mantissa), exponent), int->nat(1))
                         else
                           values(int->nat(mantissa), nat-shift-left(int->nat(1), -exponent))
                         end;
        // Find e with 10^e <= value < 10^(e+1).
        let e = floor((nat-bit-length(num) - nat-bit-length(den)) * 0.30103);
        local method value-below-10^ (e) => (_ :: <bool>)
                if (e >= 0)
                  nat-compare(num, nat-mul(den, nat-power-of-ten(e))) < 0
                else
                  nat-compare(nat-mul(num, nat-power-of-ten(-e)), den) < 0
                end
              end;
        while (~value-below-10^(e + 1)) e := e + 1 end;
        while (value-below-10^(e)) e := e - 1 end;
        // Digits: round(value * 10^(precision - 1 - e)), ties to even.
        let shift = precision - 1 - e;
        let q = if (shift >= 0)
                  nat-round-divide(nat-mul(num, nat-power-of-ten(shift)), den)
                else
                  nat-round-divide(num, nat-mul(den, nat-power-of-ten(-shift)))
                end;
        if (q = nat->int(nat-power-of-ten(precision)))
          q := nat->int(nat-power-of-ten(precision - 1));
          e := e + 1;
        end;
        let digits = integer-to-string(q);
        if (e < -4 | e >= precision)
          // Exponential notation: d.ddde+XX
          let mantissa-text = strip-trailing-zeros
                                (concat(copy-seq(digits, end: 1), ".",
                                        copy-seq(digits, start: 1)));
          let exp-text = integer-to-string(abs(e));
          concat(sign, mantissa-text,
                 iff(e < 0, "e-", "e+"),
                 iff(exp-text.size < 2, concat("0", exp-text), exp-text))
        elseif (e >= 0)
          concat(sign,
                 strip-trailing-zeros(concat(copy-seq(digits, end: e + 1), ".",
                                             copy-seq(digits, start: e + 1))))
        else
          concat(sign,
                 strip-trailing-zeros(concat("0.",
                                             make(<string>, size: -e - 1, fill: '0'),
                                             digits)))
        end
      end
  end case
end function;

// "1.500" => "1.5", "2.000" => "2", "100" => "100"
define function strip-trailing-zeros (s :: <string>) => (s :: <string>)
  if (~member?('.', s))
    s
  else
    let last = s.size - 1;
    while (s[last] == '0') last := last - 1 end;
    if (s[last] == '.') last := last - 1 end;
    copy-seq(s, end: last + 1)
  end
end function;

define function non-finite? (d :: <double-float>) => (_ :: <bool>)
  float-nan?(d) | d = $double-infinity | d = negative($double-infinity)
end function;

// Parse the output of format-double-g back to a double.
define function g-text-to-double (text :: <string>) => (d :: <double-float>)
  let negative? = text[0] == '-';
  decimal-text-to-double(copy-seq(text, start: iff(negative?, 1, 0)),
                         negative?: negative?)
end function;

// The shortest of %.15g and %.17g that round-trips, as protoc's SimpleDtoa.
define function simple-dtoa (d :: <double-float>) => (text :: <string>)
  let text = format-double-g(d, 15);
  if (non-finite?(d) | g-text-to-double(text) = d)
    text
  else
    format-double-g(d, 17)
  end
end function;

// protoc's SimpleFtoa: %.6g, or %.9g if that doesn't round-trip as a float.
define function simple-ftoa (f :: <single-float>) => (text :: <string>)
  let d = as(<double-float>, f);
  let text = format-double-g(d, 6);
  if (non-finite?(d) | as(<single-float>, g-text-to-double(text)) = f)
    text
  else
    format-double-g(d, 9)
  end
end function;
