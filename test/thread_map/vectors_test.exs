defmodule ThreadMap.VectorsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ThreadMap.Vectors

  test "packs and unpacks without losing precision" do
    numbers = [0.1, -2.5, 3.0, 1.0e-12]
    assert numbers |> Vectors.pack() |> Vectors.unpack() == numbers
  end

  property "cosine matches the formula on plain numbers" do
    check all left <- list_of(float(min: -10.0, max: 10.0), length: 8),
              right <- list_of(float(min: -10.0, max: 10.0), length: 8) do
      dot = Enum.zip_reduce(left, right, 0.0, &(&3 + &1 * &2))
      norm = fn v -> :math.sqrt(Enum.reduce(v, 0.0, &(&2 + &1 * &1))) end

      expected =
        if norm.(left) == 0.0 or norm.(right) == 0.0,
          do: 0.0,
          else: dot / (norm.(left) * norm.(right))

      assert_in_delta Vectors.cosine(Vectors.pack(left), Vectors.pack(right)), expected, 1.0e-9
    end
  end

  test "a zero vector has similarity 0 to anything" do
    assert Vectors.cosine(Vectors.pack([0.0, 0.0]), Vectors.pack([1.0, 2.0])) == 0.0
  end

  test "centroid averages packed vectors" do
    assert [[1.0, 0.0], [0.0, 1.0]]
           |> Enum.map(&Vectors.pack/1)
           |> Vectors.centroid()
           |> Vectors.unpack() ==
             [0.5, 0.5]
  end

  test "refuses unpacked lists rather than scoring them 0" do
    assert_raise FunctionClauseError, fn -> Vectors.cosine([1.0], Vectors.pack([1.0])) end
  end

  test "embedder answers are packed, and errors pass through" do
    assert {:ok, [packed]} = Vectors.pack_all({:ok, [[1.0, 2.0]]})
    assert is_binary(packed)
    assert Vectors.pack_all({:error, :down}) == {:error, :down}
  end
end
