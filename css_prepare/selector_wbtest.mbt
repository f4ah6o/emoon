///|
test "form pseudo classes preserve longer names and declaration text" {
  let sheet =
    #|input:focus,button:disabled,:focus-visible,:focus-within{content:":disabled"}
  let expected =
    #|input[data-emoon-focus],button[data-emoon-css-disabled],:focus-visible,:focus-within{content:":disabled"}
  assert_eq(normalize_selectors(sheet, true), expected)
  assert_eq(normalize_selectors(sheet, false), sheet)
}

///|
test "scrollbar pseudo normalization leaves thumb rules and values alone" {
  let sheet =
    #|.a::-webkit-scrollbar,::-webkit-scrollbar{width:5px}::-webkit-scrollbar-thumb{content:"::-webkit-scrollbar"}
  let expected =
    #|.a[data-emoon-scrollbar],[data-emoon-scrollbar]{width:5px}::-webkit-scrollbar-thumb{content:"::-webkit-scrollbar"}
  assert_eq(normalize_selectors(sheet, true), expected)
  assert_eq(normalize_selectors(sheet, false), sheet)
}

///|
test "normalize pseudo classes in selectors only" {
  let sheet =
    #|/* :empty */.a:where(:scope,*) > :where(:scope,*)[data-label=":empty"]:empty{content:":empty { :where(:scope,*)";--token::empty}
  let expected =
    #|/* :empty */.a > *[data-label=":empty"][data-emoon-css-empty]{content:":empty { :where(:scope,*)";--token::empty}
  assert_eq(normalize_selectors(sheet, true), expected)
}

///|
test "missing length defaults do not replace scoped or inline variables" {
  let names = Map::new()
  index_custom_names("<div style=\"--inline : 23px\"></div>", names)
  index_custom_names("[data-theme=dark]{--dark:7px}", names)
  let source =
    #|.a{font:var(--missing,14px) sans-serif;margin:-10px calc(-1 * var(--inline,8px)) var(--dark,12px);content:"var(--missing,14px)"}
  let expected =
    #|.a{font:14px sans-serif;margin:-10px calc(-1*var(--inline,8px)) var(--dark,12px);content:"var(--missing,14px)"}
  assert_eq(normalize_lengths(source, names), expected)
}
