defmodule ThreadMap.Sources.PublicAddress do
  @moduledoc """
  Resolves a host name a visitor supplied and checks that every address it
  resolves to is on the public internet, so a link can never make the server
  fetch from itself, its private network or a cloud metadata service. The
  caller then connects to the address returned here, not to the name, so the
  name cannot be re-pointed at a private address between the check and the
  request (DNS rebinding). See ADR 0017.
  """

  import Bitwise

  # Blocks that are not ordinary public unicast addresses (RFC 6890 and
  # successors): {first address, prefix length}.
  @ipv4_blocked [
    {{0, 0, 0, 0}, 8},
    {{10, 0, 0, 0}, 8},
    {{100, 64, 0, 0}, 10},
    {{127, 0, 0, 0}, 8},
    {{169, 254, 0, 0}, 16},
    {{172, 16, 0, 0}, 12},
    {{192, 0, 0, 0}, 24},
    {{192, 0, 2, 0}, 24},
    {{192, 88, 99, 0}, 24},
    {{192, 168, 0, 0}, 16},
    {{198, 18, 0, 0}, 15},
    {{198, 51, 100, 0}, 24},
    {{203, 0, 113, 0}, 24},
    {{224, 0, 0, 0}, 4},
    {{240, 0, 0, 0}, 4}
  ]

  @ipv6_blocked [
    {{0, 0, 0, 0, 0, 0, 0, 0}, 96},
    {{0x0100, 0, 0, 0, 0, 0, 0, 0}, 64},
    {{0x2001, 0x0DB8, 0, 0, 0, 0, 0, 0}, 32},
    {{0x2001, 0, 0, 0, 0, 0, 0, 0}, 23},
    {{0xFC00, 0, 0, 0, 0, 0, 0, 0}, 7},
    {{0xFE80, 0, 0, 0, 0, 0, 0, 0}, 10},
    {{0xFF00, 0, 0, 0, 0, 0, 0, 0}, 8}
  ]

  @doc """
  The address to connect to for `host`: `{:ok, ip}` when it resolves and
  every address it resolves to is public, `{:error, :not_public}` when any is
  not, and `{:error, :not_found}` when it does not resolve. IPv4 is preferred.
  """
  @spec resolve(String.t()) :: {:ok, :inet.ip_address()} | {:error, :not_public | :not_found}
  def resolve(host) do
    resolver = Application.get_env(:thread_map, __MODULE__, [])[:resolver] || (&lookup/1)

    case resolver.(host) do
      [] ->
        {:error, :not_found}

      addresses ->
        if Enum.all?(addresses, &public?/1),
          do: {:ok, preferred(addresses)},
          else: {:error, :not_public}
    end
  end

  defp lookup(host) do
    name = String.to_charlist(host)

    for family <- [:inet, :inet6],
        {:ok, addresses} <- [:inet.getaddrs(name, family)],
        address <- addresses,
        do: address
  end

  defp preferred(addresses), do: Enum.find(addresses, &(tuple_size(&1) == 4)) || hd(addresses)

  @doc "Is this an ordinary public unicast address?"
  @spec public?(:inet.ip_address()) :: boolean()
  def public?({_, _, _, _} = ip), do: not Enum.any?(@ipv4_blocked, &in_block?(ip, &1, 8))

  # IPv4-mapped (::ffff:a.b.c.d) and NAT64 (64:ff9b::a.b.c.d) addresses reach
  # the IPv4 address inside them, so judge that one.
  def public?({0, 0, 0, 0, 0, 0xFFFF, high, low}), do: public?(ipv4(high, low))
  def public?({0x64, 0xFF9B, 0, 0, 0, 0, high, low}), do: public?(ipv4(high, low))

  def public?({_, _, _, _, _, _, _, _} = ip),
    do: not Enum.any?(@ipv6_blocked, &in_block?(ip, &1, 16))

  defp ipv4(high, low), do: {high >>> 8, high &&& 0xFF, low >>> 8, low &&& 0xFF}

  defp in_block?(ip, {base, prefix}, bits_per_part) do
    to_integer(ip, bits_per_part) >>> (tuple_size(ip) * bits_per_part - prefix) ==
      to_integer(base, bits_per_part) >>> (tuple_size(ip) * bits_per_part - prefix)
  end

  defp to_integer(ip, bits_per_part),
    do: ip |> Tuple.to_list() |> Enum.reduce(0, &(&2 <<< bits_per_part ||| &1))

  @doc "An address as it goes in a URL: `1.2.3.4`, or `[2001:db8::1]`."
  @spec url_host(:inet.ip_address()) :: String.t()
  def url_host({_, _, _, _} = ip), do: ip |> :inet.ntoa() |> to_string()
  def url_host(ip), do: "[" <> (ip |> :inet.ntoa() |> to_string()) <> "]"
end
