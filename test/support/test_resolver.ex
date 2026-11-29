defmodule ThreadMap.TestResolver do
  @moduledoc """
  Stands in for DNS in tests: `internal.example.com` resolves to a private
  address, `nowhere.example.com` to nothing, and every other host to a public one.
  """

  def lookup("internal.example.com"), do: [{93, 184, 216, 34}, {10, 0, 0, 5}]
  def lookup("nowhere.example.com"), do: []
  def lookup(_host), do: [{93, 184, 216, 34}]
end
