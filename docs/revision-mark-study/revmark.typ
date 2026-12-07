// ============================================================
//  改訂マーク（△）の試作 第 2 版: 描画（docs/revision-mark-study.md §4.1・§4.4・§6）
//
//  **試作であり、テンプレートには組み込んでいない。**
//  lib.typ の「横向きページの様式」（_side-furniture）より前にこのファイルの中身を置き、
//  ページの背景 2 か所の _apply-page-start() の直後で _revmarks(...) を呼ぶ:
//    縦: _revmarks(FRAME-P-POS, FRAME-P-SIZE, PAGE-P-MARGIN, paper-h: 297mm)
//    横: _revmarks(FRAME-L-POS, FRAME-L-SIZE, PAGE-L-MARGIN, paper-h: 210mm, paper-w: 297mm,
//                  xoff: measure(_docnum-strip("X")).height)
//
//  記法（2026-12-07 の回答）:
//    - 1〜2 行の変更 … 行ごとに △
//    - 3 行以上     … 始まりの行に △、終わりの行に △、その間を縦線
//    - 全頁改訂     … 外枠の上端に △、その下に縦書きで「全頁改訂」（行ごとのマークは描かない）
//    - 本頁追加     … 同じ形で「本頁追加」（その頁の内容がすべて追加のとき）
//    - 図の差し替え … 図の上端〜下端を変更範囲にする（3 行以上の書き方になる）
//
//  本文側の印（design-doc.lua が差し込む）:
//    #_rev-s(id, op: "chg"|"add"|"keep", g: グループ, rep: false)  … 範囲の始まり（インライン。幅も高さも無い）
//    #_rev-e(id, rep: false)                                    … 範囲の終わり
//    #_rev-bs(id, ...) / #_rev-be(id, ...)                      … ブロックの前後（段落を持たない図・コード）
//    #_rev-h(id, target, ...)                                   … 見出し（位置は見出しのラベルから引く）
//    #_rev-d(id, g: グループ, ds: none)                          … 削除点（ds で描き方を個別に指定できる）
//  op: "chg" 変更、"add" 追加、"keep" 変わっていない内容（全頁の判定に使う。描かない）。
//  g: 間に変わっていない内容を挟まずに続く変更は同じグループにし、1 つの範囲として描く。
//  rep: 表の列見出し行。改ページのたびに繰り返されるので、頁ごとに別の範囲として扱う。
// ============================================================
#let REVMARK-GAP = 1.2mm          // 外枠の右辺（横ページは資料番号欄）と記号の間
#let REVMARK-W = 3.2mm            // △ の幅
#let REVMARK-H = 2.8mm            // △ の高さ
#let REVMARK-STROKE = 0.6pt + black
#let REVMARK-BAR = 0.6pt + black  // 連続行の縦線
#let REVMARK-CAP = 0.7 * 10.5pt   // 行の上端からベースラインまで（本文の字の高さ）
#let REVMARK-PITCH = 0.7 * 10.5pt + 0.9 * 10.5pt   // 本文の行送り（ベースライン間）
#let REVMARK-RUN = 3              // この行数以上を「連続行」の書き方にする
#let REVMARK-VTEXT = 7.5pt        // 全頁改訂・本頁追加の縦書きの文字の大きさ
#let REVMARK-DEL = state("ddq-rev-del", "inv")    // 削除点: "inv"（▽）| "tick"（△ と、削除位置を指す短い横線）
#let REVMARK-STYLE = state("ddq-rev-style", "on")   // "on" | "debug" | "off"（off は印を置くが描かない）

#let _rev-s(id, op: "chg", g: none, rep: false) = box(width: 0pt, height: 0pt)[#metadata((k: "s", id: id, op: op, g: g, rep: rep))<ddq-rev>]
#let _rev-e(id, rep: false) = box(width: 0pt, height: 0pt)[#metadata((k: "e", id: id, rep: rep))<ddq-rev>]
#let _rev-bs(id, op: "chg", g: none) = [#metadata((k: "bs", id: id, op: op, g: g))<ddq-rev>]
#let _rev-be(id) = [#metadata((k: "be", id: id))<ddq-rev>]
#let _rev-h(id, target, op: "chg", g: none) = [#metadata((k: "h", id: id, target: target, op: op, g: g))<ddq-rev>]
#let _rev-d(id, g: none, ds: none) = box(width: 0pt, height: 0pt)[#metadata((k: "d", id: id, op: "del", g: g, ds: ds))<ddq-rev>]

#let _rev-tri = polygon(stroke: REVMARK-STROKE,
  (0mm, REVMARK-H), (REVMARK-W / 2, 0mm), (REVMARK-W, REVMARK-H))

#let _rev-inv = polygon(stroke: REVMARK-STROKE,
  (0mm, 0mm), (REVMARK-W, 0mm), (REVMARK-W / 2, REVMARK-H))

#let _rev-key(p) = p.page * 100000 + p.y.mm()

// 範囲 id → (s, e, op, g)
// 行の折り返し位置に置かれた印の補正: 範囲の始まりが行末（本文域の右端）にあれば次の行の、
// 終わりが行頭（本文域の左端）にあれば前の行の印とみなす（幅 0 の印は折り返しの手前の行に付くため）
// ブロックの前後の印（bs/be）は、ブロックが次の頁へ送られると頁の端に付く
// （前の印は前の頁の下端、後ろの印は次の頁の上端）。それぞれ正しい頁へ寄せる
#let _rev-ranges(x-left: none, x-right: none, y-top: none, y-bot: none) = {
  let r = (:)
  for m in query(<ddq-rev>) {
    let v = m.value
    let pos = m.location().position()
    // 繰り返される列見出し行は、頁ごとに別の範囲にする
    let id = if v.at("rep", default: false) { v.id + "@" + str(pos.page) } else { v.id }
    let cur = r.at(id, default: (s: none, e: none, op: none, g: none, ds: none))
    if "op" in v { cur.op = v.op }
    if "ds" in v and v.ds != none { cur.ds = v.ds }
    if "g" in v and v.g != none {
      cur.g = if v.at("rep", default: false) { str(v.g) + "@" + str(pos.page) } else { v.g }
    }
    let start = none
    let end = none
    if v.k == "h" {
      let hit = query(label(v.target))
      if hit.len() == 0 { continue }
      let hp = hit.first().location().position()
      start = (page: hp.page, x: hp.x, y: hp.y + REVMARK-CAP)
      end = start
    } else if v.k == "bs" {
      start = (page: pos.page, x: pos.x, y: pos.y + REVMARK-CAP)
      if y-bot != none and pos.y >= y-bot - 1mm { start = (page: pos.page + 1, x: pos.x, y: y-top + REVMARK-CAP) }
    } else if v.k == "be" {
      end = (page: pos.page, x: pos.x, y: pos.y - 2mm)
      if y-top != none and pos.y <= y-top + 1mm and pos.page > 1 { end = (page: pos.page - 1, x: pos.x, y: y-bot - 2mm) }
    } else if v.k == "s" {
      start = pos
      if x-right != none and pos.x >= x-right - 0.5pt { start = (page: pos.page, x: x-left, y: pos.y + REVMARK-PITCH) }
    } else if v.k == "e" {
      end = pos
      if x-left != none and pos.x <= x-left + 0.5pt { end = (page: pos.page, x: x-right, y: pos.y - REVMARK-PITCH) }
    } else if v.k == "d" {
      start = pos
      end = pos
    }
    if start != none and (cur.s == none or _rev-key(start) < _rev-key(cur.s)) { cur.s = start }
    if end != none and (cur.e == none or _rev-key(end) > _rev-key(cur.e)) { cur.e = end }
    r.insert(id, cur)
  }
  r
}

// 縦書きの札（全頁改訂・本頁追加）
#let _rev-pagemark(word) = stack(dir: ttb, spacing: 1mm,
  _rev-tri,
  stack(dir: ttb, spacing: 0.6pt,
    ..word.clusters().map(c => box(width: REVMARK-W, align(center, text(size: REVMARK-VTEXT, c))))))

// frame-pos / frame-size: 外枠。margin: 本文の余白（連続行の線を頁の上下でどこまで引くか）。
// xoff: 外枠の右辺からさらに避ける幅（横ページの資料番号欄）
#let _revmarks(frame-pos, frame-size, margin, paper-h: 297mm, paper-w: 210mm, xoff: 0mm) = context {
  let p = here().page()
  let style = REVMARK-STYLE.final()
  if style == "off" { return }
  let x = frame-pos.x + frame-size.width + xoff + REVMARK-GAP
  let body-top = margin.top
  let body-bot = paper-h - margin.bottom
  let rs = _rev-ranges(x-left: margin.left, x-right: paper-w - margin.right, y-top: margin.top, y-bot: paper-h - margin.bottom).values().filter(u => u.s != none)
  let on(u) = u.s.page <= p and p <= (if u.e == none { u.s } else { u.e }).page
  let units = rs.filter(u => u.op != "keep" and on(u))
  if units.len() == 0 { return }
  // 全頁の判定: この頁に「変わっていない内容」が 1 つも無い
  let keeps = rs.filter(u => u.op == "keep" and on(u))
  if keeps.len() == 0 {
    let word = if units.all(u => u.op == "add") { "本頁追加" } else { "全頁改訂" }
    place(top + left, dx: x, dy: frame-pos.y + 1mm, _rev-pagemark(word))
    return
  }
  // グループごとに 1 つの範囲にまとめる（この頁に掛かる部分だけでなく、範囲全体の始まり・終わり）
  let groups = (:)
  for u in rs.filter(u => u.op != "keep") {
    let gid = if u.g == none { repr(u.s) } else { str(u.g) }
    let e = if u.e == none { u.s } else { u.e }
    let cur = groups.at(gid, default: (s: u.s, e: e, del: true, ms: (), ds: u.ds))
    if _rev-key(u.s) < _rev-key(cur.s) { cur.s = u.s }
    if _rev-key(e) > _rev-key(cur.e) { cur.e = e }
    if u.op != "del" { cur.del = false }
    cur.ms.push((s: u.s, e: e))
    groups.insert(gid, cur)
  }
  // 範囲 g の頁 q の部分: 上端・下端のベースラインと、頁の上下の端まで続くか。
  // 頁をまたいで続く段落は本文域の上下まで、表の行のように頁の途中から始まる要素は
  // その要素の位置から（繰り返される列見出しの下から）にする。
  let seg(g, q) = {
    let cont-in = g.ms.any(m => m.s.page < q and q <= m.e.page)
    let cont-out = g.ms.any(m => m.s.page <= q and q < m.e.page)
    let tops = g.ms.filter(m => m.s.page == q).map(m => m.s.y)
    let bots = g.ms.filter(m => m.e.page == q).map(m => m.e.y)
    let t = if cont-in or tops.len() == 0 { body-top + REVMARK-CAP } else { calc.min(..tops) }
    let b = if cont-out or bots.len() == 0 { body-bot } else { calc.max(..bots) }
    (t: t, b: b, lines: calc.max(1, calc.round((b - t) / REVMARK-PITCH) + 1), edge-t: cont-in, edge-b: cont-out)
  }
  let tri-at(yb) = place(top + left, dx: x, dy: yb - REVMARK-CAP / 2 - REVMARK-H / 2, _rev-tri)
  let bar(y0, y1) = place(top + left, dx: x + REVMARK-W / 2, dy: y0,
    line(start: (0mm, 0mm), end: (0mm, y1 - y0), stroke: REVMARK-BAR))
  for (gid, g) in groups {
    if p < g.s.page or p > g.e.page { continue }
    let sg = seg(g, p)
    if style == "debug" {
      place(top + left, dx: 0mm, dy: sg.t, line(length: 297mm, stroke: 0.2pt + red))
    }
    let first = p == g.s.page
    let last = p == g.e.page
    if g.del {
      // 削除だけ（追加・変更を伴わない）: 直後の行の上の行間に削除点の印
      let yg = g.s.y - REVMARK-CAP - (REVMARK-PITCH - REVMARK-CAP) / 2
      if (if g.ds != none { g.ds } else { REVMARK-DEL.final() }) == "inv" {
        place(top + left, dx: x, dy: yg - REVMARK-H / 2, _rev-inv)
      } else {
        place(top + left, dx: x, dy: yg - REVMARK-H / 2, _rev-tri)
        place(top + left, dx: x - REVMARK-GAP - 3mm, dy: yg, line(length: 3mm + REVMARK-GAP, stroke: REVMARK-BAR))
      }
      continue
    }
    // 行数（頁をまたぐときは、各頁の行数を足して数える）
    let n = range(g.s.page, g.e.page + 1).map(q => seg(g, q).lines).sum()
    if n < REVMARK-RUN {
      // 1〜2 行: 行ごとに △
      tri-at(sg.t)
      if sg.lines == 2 { tri-at(sg.b) }
    } else {
      // 3 行以上: 始まりと終わりの行に △、間を縦線
      let ytri-bot(yb) = yb - REVMARK-CAP / 2 + REVMARK-H / 2
      let ytri-top(yb) = yb - REVMARK-CAP / 2 - REVMARK-H / 2
      if first { tri-at(g.s.y) }
      if last { tri-at(g.e.y) }
      let y0 = if first { ytri-bot(g.s.y) } else if sg.edge-t { body-top } else { sg.t - REVMARK-CAP }
      let y1 = if last { ytri-top(g.e.y) } else if sg.edge-b { body-bot } else { sg.b }
      if y1 > y0 { bar(y0, y1) }
    }
  }
}
