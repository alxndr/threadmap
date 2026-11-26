defmodule ThreadMap.Vectors do
  @moduledoc "Small vector helpers for shortlisting by cosine similarity."

  @spec cosine([number()], [number()]) :: float()
  def cosine(left, right) do
    {dot, left_norm, right_norm} =
      Enum.zip_reduce(left, right, {0.0, 0.0, 0.0}, fn l, r, {dot, ln, rn} ->
        {dot + l * r, ln + l * l, rn + r * r}
      end)

    if left_norm == 0.0 or right_norm == 0.0,
      do: 0.0,
      else: dot / :math.sqrt(left_norm * right_norm)
  end

  @spec centroid([[number()]]) :: [float()] | nil
  def centroid([]), do: nil

  def centroid([first | _] = vectors) do
    count = length(vectors)
    zero = List.duplicate(0.0, length(first))

    vectors
    |> Enum.reduce(zero, fn vector, sums -> Enum.zip_with(vector, sums, &(&1 + &2)) end)
    |> Enum.map(&(&1 / count))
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
