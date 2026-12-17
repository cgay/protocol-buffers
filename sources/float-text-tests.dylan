Module: protocol-buffers-test-suite
Synopsis: Tests for float-text.dylan

define test test-decimal-text-to-double ()
  assert-equal(0.1d0, decimal-text-to-double("0.1"));
  assert-equal(52000.0d0, decimal-text-to-double("52e3"));
  assert-equal(-1.5d0, decimal-text-to-double("1.5", negative?: #t));
  assert-equal(1.0d0 / 3.0d0, decimal-text-to-double("0.33333333333333331"));
  // Largest double, smallest normal and smallest subnormal.
  assert-equal("1.7976931348623157e+308",
               simple-dtoa(decimal-text-to-double("1.7976931348623157e308")));
  assert-equal("4.94065645841247e-324", simple-dtoa(decimal-text-to-double("5e-324")));
  assert-equal("2.2250738585072014e-308",
               simple-dtoa(decimal-text-to-double("2.2250738585072014e-308")));
  assert-equal(1.0d0 / 0.0d0, decimal-text-to-double("1e400"));
  assert-equal(0.0d0, decimal-text-to-double("1e-400"));
  assert-signals(<protocol-buffer-error>, decimal-text-to-double("1.2.3"));
  assert-signals(<protocol-buffer-error>, decimal-text-to-double("e5"));
end test;

// Expected values are from C's printf, via protoc's SimpleDtoa/SimpleFtoa.
define test test-simple-dtoa ()
  for (item in list(list(0.1d0, "0.1"),
                    list(52000.0d0, "52000"),
                    list(decimal-text-to-double("1e100"), "1e+100"),
                    list(1.0d0 / 3.0d0, "0.33333333333333331"),
                    list(0.0001d0, "0.0001"),
                    list(0.00001d0, "1e-05"),
                    list(-1.5d0, "-1.5"),
                    list(2.5d-10, "2.5e-10"),
                    list(1.0d15, "1e+15"),
                    list(100.0d0, "100"),
                    list(0.0d0, "0"),
                    list(1.0d0 / 0.0d0, "inf"),
                    list(-1.0d0 / 0.0d0, "-inf")))
    let (d, text) = apply(values, item);
    assert-equal(text, simple-dtoa(d), sformat("simple-dtoa(%=)", d));
  end;
end test;

define test test-simple-ftoa ()
  assert-equal("0.1", simple-ftoa(as(<single-float>, 0.1d0)));
  assert-equal("51.5", simple-ftoa(51.5s0));
  assert-equal("0.333333343", simple-ftoa(as(<single-float>, 1.0d0 / 3.0d0)));
end test;
