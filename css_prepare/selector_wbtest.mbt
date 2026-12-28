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
  let names = Map([])
  index_custom_names("<div style=\"--inline : 23px\"></div>", names)
  index_custom_names("[data-theme=dark]{--dark:7px}", names)
  let source =
    #|.a{font:var(--missing,14px) sans-serif;margin:-10px calc(-1 * var(--inline,8px)) var(--dark,12px);content:"var(--missing,14px)"}
  let expected =
    #|.a{font:14px sans-serif;margin:-10px calc(-1*var(--inline,8px)) var(--dark,12px);content:"var(--missing,14px)"}
  assert_eq(normalize_lengths(source, names), expected)
}

///|
test "rewrite live hover selectors without changing media conditions and literal content" {
  let input =
    #|@media (hover:hover){.card:hover i,[data-label=":hover"]:hover{content:":hover";--a::hover}}
    #|button:not(:hover),:hovering,.\:hover{color:blue}
    #|@supports selector(:hover){:hover{color:green}}
  let expected =
    #|@media (hover:hover){.card[data-emoon-hover] i,[data-label=":hover"][data-emoon-hover]{content:":hover";--a::hover}}
    #|button:not([data-emoon-hover]),:hovering,.\:hover{color:blue}
    #|@supports selector(:hover){[data-emoon-hover]{color:green}}
  assert_eq(normalize_selectors(input, true), expected)
  assert_eq(normalize_selectors(input, false), input)
}

///|
test "desktop pointer media filters false branches without changing unrelated queries" {
  let sheet =
    #|@media (hover: none), (pointer: coarse){a{color:red}}
    #|@media (any-pointer:none),(max-width:400px){p{color:blue}}
    #|@media not screen and (any-hover:none){b:hover{color:black}}
    #|@media (hover: hover) and (pointer: fine){i{color:white}}
    #|@media (hover:none) or (width < 240px){p{color:blue}}
    #|.demo{content:"@media (hover:none){ }"}
  let expected =
    #|@media not all, not all{a{color:red}}
    #|@media not all, (max-width:400px){p{color:blue}}
    #|@media all{b[data-emoon-hover]{color:black}}
    #|@media (hover: hover) and (pointer: fine){i{color:white}}
    #|@media (hover:none) or (width < 240px){p{color:blue}}
    #|.demo{content:"@media (hover:none){ }"}
  assert_eq(normalize_selectors(sheet, true), expected)
  assert_eq(normalize_selectors(sheet, false), sheet)
  assert_eq(normalize_selectors("@media (pointer:coarse){i{width:0}}", true),
    "@media not all{i{width:0}}")
}

///|
test "desktop pointer media and hover accept ASCII case-insensitive keywords" {
  assert_eq(normalize_selectors("@MEDIA (HOVER: NONE){a:HOVER{color:red}}", true),
    "@MEDIA not all{a[data-emoon-hover]{color:red}}")
  assert_eq(normalize_selectors("@media (POINTER: COARSE){b{color:blue}}", true),
    "@media not all{b{color:blue}}")
}

///|
test "generated pseudo-elements keep the implicit universal subject" {
  let sheet =
    #|.group>:before,.group > ::after,.list ::before,.item+::after,.item ~ :before{content:"text"}
    #|.fixed::after,p:before,.group>*::before,:before,::after{color:red}
  let expected =
    #|.group>*:before,.group > *::after,.list *::before,.item+*::after,.item ~ *:before{content:"text"}
    #|.fixed::after,p:before,.group>*::before,*:before,*::after{color:red}
  assert_eq(normalize_selectors(sheet, true), expected)
  assert_eq(normalize_selectors(sheet, false), sheet)
}

///|
test "generated selectors distinguish comments, queries and declaration values" {
  let sheet =
    #|@supports selector(:before){.one/**/::before,.two>/**/::after,[data-title=":before"]::after{content:":before";--token: ::after}}
    #|.x:beforehand,.y::after-effect,.escaped\>:after,.c\+::after{color:blue}
    #|.tag:BEFORE,.tag> ::AfTeR,.x:before語{color:green}
  let expected =
    #|@supports selector(:before){.one/**/::before,.two>/**/*::after,[data-title=":before"]::after{content:":before";--token: ::after}}
    #|.x:beforehand,.y::after-effect,.escaped\>:after,.c\+::after{color:blue}
    #|.tag:before,.tag> *::after,.x:before語{color:green}
  assert_eq(normalize_selectors(sheet, true), expected)
}

///|
test "hex escape terminators are not implicit descendant combinators" {
  let sheet =
    #|.x\20 ::before,.x\000020 ::AFTER,.x\2b  ::after,.g>/**/::before{content:"ok"}
  let expected =
    #|.x\20 ::before,.x\000020 ::after,.x\2b  *::after,.g>/**/*::before{content:"ok"}
  assert_eq(normalize_selectors(sheet, true), expected)
}
