defmodule ThreadMap.Vectors do
  @moduledoc """
  Embedding vectors and the small helpers that shortlist by cosine
  similarity.

  A vector is kept packed: a binary of 64-bit floats. Binaries this size live
  outside process heaps and are shared, not copied, between processes, so the
  many matching tasks that each read every idea's embedding do not each hold
  a copy of them. A list of numbers took about ten times the memory and was
  copied into every task. Embedder output goes through `pack/1` as it
  arrives. 64-bit floats keep similarities exactly as before.
  """

  @type t :: binary()

  @doc "Packs a list of numbers into a vector."
  @spec pack([number()]) :: t()
  def pack(numbers) when is_list(numbers),
    do: for(number <- numbers, into: <<>>, do: <<number / 1::float-64-native>>)

  @doc "Packs each vector in an embedder's `{:ok, vectors}` answer; errors pass through."
  def pack_all({:ok, vectors}), do: {:ok, Enum.map(vectors, &pack/1)}
  def pack_all(error), do: error

  @doc "The numbers in a vector."
  @spec unpack(t()) :: [float()]
  def unpack(vector), do: for(<<number::float-64-native <- vector>>, do: number)

  @spec cosine(t(), t()) :: float()
  def cosine(left, right) when is_binary(left) and is_binary(right) do
    {dot, left_norm, right_norm} = sums(left, right, 0.0, 0.0, 0.0)

    if left_norm == 0.0 or right_norm == 0.0,
      do: 0.0,
      else: dot / :math.sqrt(left_norm * right_norm)
  end

  defp sums(
         <<l::float-64-native, left::binary>>,
         <<r::float-64-native, right::binary>>,
         dot,
         ln,
         rn
       ),
       do: sums(left, right, dot + l * r, ln + l * l, rn + r * r)

  defp sums(_left, _right, dot, ln, rn), do: {dot, ln, rn}

  @spec centroid([t()]) :: t() | nil
  def centroid([]), do: nil

  def centroid([first | _] = vectors) when is_binary(first) do
    count = length(vectors)
    zero = List.duplicate(0.0, div(byte_size(first), 8))

    vectors
    |> Enum.reduce(zero, fn vector, totals ->
      Enum.zip_with(unpack(vector), totals, &(&1 + &2))
    end)
    |> Enum.map(&(&1 / count))
    |> pack()
  end

  @doc """
  The `count` items nearest to `query`, highest similarity first. Ties break on
  `key_fun` so results are deterministic.
  """
  def nearest(query, items, count, vector_fun, key_fun) do
    items
    |> Enum.map(fn item -> {cosine(query, vector_fun.(item)), item} end)
    |> Enum.sort_by(fn {similarity, item} -> {-similarity, key_fun.(item)} end)
    |> Enum.take(count)
    |> Enum.map(&elem(&1, 1))
  end
end
