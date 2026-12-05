include CCMap.Make (struct
    type t = int * int

    let compare (x0, y0) (x1, y1) =
      match Int.compare x0 x1 with
      | 0 -> Int.compare y0 y1
      | n -> n
  end)

