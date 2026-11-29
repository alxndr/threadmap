defmodule ThreadMap.Sources.PublicAddressTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Sources.PublicAddress

  test "ordinary public addresses pass" do
    for ip <- [
          {8, 8, 8, 8},
          {1, 1, 1, 1},
          {93, 184, 216, 34},
          {0x2606, 0x4700, 0, 0, 0, 0, 0, 0x1111}
        ] do
      assert PublicAddress.public?(ip), inspect(ip)
    end
  end

  test "private, loopback, link-local, metadata and reserved addresses are refused" do
    for ip <- [
          {127, 0, 0, 1},
          {10, 1, 2, 3},
          {172, 16, 0, 1},
          {172, 31, 255, 255},
          {192, 168, 1, 1},
          {169, 254, 169, 254},
          {100, 64, 0, 1},
          {0, 0, 0, 0},
          {224, 0, 0, 1},
          {255, 255, 255, 255},
          {0, 0, 0, 0, 0, 0, 0, 1},
          {0xFD00, 0, 0, 0, 0, 0, 0, 1},
          {0xFE80, 0, 0, 0, 0, 0, 0, 1},
          {0, 0, 0, 0, 0, 0xFFFF, 0x7F00, 0x0001},
          {0x64, 0xFF9B, 0, 0, 0, 0, 0x0A00, 0x0001}
        ] do
      refute PublicAddress.public?(ip), inspect(ip)
    end
  end

  test "addresses just outside a private block are public" do
    assert PublicAddress.public?({172, 32, 0, 1})
    assert PublicAddress.public?({11, 0, 0, 1})
    assert PublicAddress.public?({0, 0, 0, 0, 0, 0xFFFF, 0x0808, 0x0808})
  end

  test "url_host brackets IPv6" do
    assert PublicAddress.url_host({1, 2, 3, 4}) == "1.2.3.4"
    assert PublicAddress.url_host({0x2001, 0xDB8, 0, 0, 0, 0, 0, 1}) == "[2001:db8::1]"
  end
end
