// ============================================================
//  改訂記号（△）の試作: 描画（docs/revision-mark-study.md §4.1）
//
//  **試作であり、テンプレートには組み込んでいない。** 検証に使った形のまま残す。
//  lib.typ の「横向きページの様式」（_side-furniture）より前にこのファイルの中身を置き、
//  ページの背景 2 か所の _apply-page-start() の直後で _revmarks(...) を呼んで試した:
//    縦: _revmarks(FRAME-P-POS, FRAME-P-SIZE, pagemark-at: (...))
//    横: _revmarks(FRAME-L-POS, FRAME-L-SIZE, xoff: measure(_docnum-strip("X")).height, pagemark-at: (...))
//  記号の形・連続行の線・全ページ改訂の印は仮のもの（記法は別途調査）。
//
//  本文側（design-doc.lua が差し込む想定）:
//    #_rev-s("r12")  … 変更範囲の始まり（インライン。幅も高さも持たない）
//    #_rev-e("r12")  … 変更範囲の終わり
//  同じ id の s/e は複数あってよい（表の行は各セルに s/e を置く）。
//  始まり＝最も前の s、終わり＝最も後ろの e とする。
//
//  様式側（ページの背景）:
//    各ページで、そのページに掛かる範囲を集め、外枠の右辺の外に描く。
// ============================================================
#let REVMARK-GAP = 1.2mm          // 外枠の右辺（横ページは資料番号欄）と記号の間
#let REVMARK-W = 3.2mm            // △ の幅
#let REVMARK-H = 2.8mm            // △ の高さ
#let REVMARK-STROKE = 0.6pt + black
#let REVMARK-BAR = 0.6pt + black  // 連続行の縦線
#let REVMARK-PAGE-RATIO = 0.8     // ページの本文域のこの割合以上が変更なら「全ページ改訂」扱い
#let REVMARK-CAP = 0.7 * 10.5pt
#let REVMARK-STYLE = state("ddq-rev-style", "bar")   // "bar" | "each" | "debug" | "off"（off は印を置くが描かない。組版の比較用）

// 幅・高さ 0 の box に入れる。素の metadata は段落の先頭・末尾に置くと段落の外
// （前後の段落間）に位置が付いてしまうため（試作で実測）。box に入れると、どこに置いても
// 「その行のベースライン」の位置になる。
#let _rev-s(id) = box(width: 0pt, height: 0pt)[#metadata((k: "s", id: id))<ddq-rev>]
#let _rev-e(id) = box(width: 0pt, height: 0pt)[#metadata((k: "e", id: id))<ddq-rev>]
// 見出し: 見出しの本文に印を入れると目次（outline）にも写り、目次のページに印が出る。
// 見出しの外（直後）に置き、位置は見出し自身のラベルから引く。
// 段落を持たないブロック（コード・図）: 素の metadata をブロックの前後に置く。
// 位置は「ブロックの上端」「ブロックの下端の後ろ」になる（試作で実測）。
#let _rev-bs(id) = [#metadata((k: "bs", id: id))<ddq-rev>]
#let _rev-be(id) = [#metadata((k: "be", id: id))<ddq-rev>]
#let _rev-h(id, target) = [#metadata((k: "h", id: id, target: target))<ddq-rev>]

#let _rev-tri = polygon(stroke: REVMARK-STROKE,
  (0mm, REVMARK-H), (REVMARK-W / 2, 0mm), (REVMARK-W, REVMARK-H))

// 位置の大小比較用のキー（ページ → y）
#let _rev-key(p) = p.page * 100000 + p.y.mm()

// 範囲 id → (s: 位置, e: 位置) を作る。
#let _rev-ranges() = {
  let r = (:)
  for m in query(<ddq-rev>) {
    let v = m.value
    let pos = m.location().position()
    let cur = r.at(v.id, default: (s: none, e: none))
    if v.k == "h" {
      let hit = query(label(v.target))
      if hit.len() == 0 { continue }
      let hp = hit.first().location().position()
      // 見出しの位置は行の上端。ベースラインに直す
      pos = (page: hp.page, x: hp.x, y: hp.y + REVMARK-CAP)
      cur = (s: pos, e: pos)
    } else if v.k == "bs" or v.k == "be" {
      // ブロックの上端/下端をベースライン相当に直す
      let y = if v.k == "bs" { pos.y + REVMARK-CAP } else { pos.y - 2mm }
      pos = (page: pos.page, x: pos.x, y: y)
      if v.k == "bs" {
        if cur.s == none or _rev-key(pos) < _rev-key(cur.s) { cur.s = pos }
      } else {
        if cur.e == none or _rev-key(pos) > _rev-key(cur.e) { cur.e = pos }
      }
    } else if v.k == "s" {
      if cur.s == none or _rev-key(pos) < _rev-key(cur.s) { cur.s = pos }
    } else {
      if cur.e == none or _rev-key(pos) > _rev-key(cur.e) { cur.e = pos }
    }
    r.insert(v.id, cur)
  }
  r
}

// マーカーの y は「その行のベースライン」（box に入れた場合。試作で実測）。
// 行の上端はそこから cap-height だけ上。

// frame-pos / frame-size: 外枠。xoff: 外枠の右辺からさらに避ける幅（横ページの資料番号欄）
#let _revmarks(frame-pos, frame-size, xoff: 0mm, pagemark-at: none) = context {
  let p = here().page()
  let style = REVMARK-STYLE.final()
  if style == "off" { return }
  let x = frame-pos.x + frame-size.width + xoff + REVMARK-GAP
  let ytop = frame-pos.y + 3mm
  let ybot = frame-pos.y + frame-size.height - 3mm
  let segs = ()
  for (id, rg) in _rev-ranges() {
    let s = rg.s
    let e = if rg.e == none { s } else { rg.e }
    if s == none or p < s.page or p > e.page { continue }
    let y0 = if p == s.page { s.y - REVMARK-CAP } else { ytop }
    let y1 = if p == e.page { e.y } else { ybot }
    segs.push((id: id, y0: y0, y1: y1, first: p == s.page, last: p == e.page))
  }
  if segs.len() == 0 { return }
  // 全ページ改訂の判定: 掛かっている範囲の合計がページの本文域の一定割合以上
  let covered = segs.map(g => g.y1 - g.y0).sum()
  if pagemark-at != none and covered >= REVMARK-PAGE-RATIO * (ybot - ytop) {
    place(top + left, dx: pagemark-at.x, dy: pagemark-at.y,
      box(stroke: REVMARK-STROKE, inset: 1mm, text(size: 8pt)[△ 全頁]))
    return
  }
  for g in segs {
    if style == "debug" {
      place(top + left, dx: 0mm, dy: g.y0, line(length: 210mm, stroke: 0.2pt + red))
    }
    let single = (g.y1 - g.y0) < 1.5 * REVMARK-CAP + 0.5mm
    let ymid0 = g.y0 + REVMARK-CAP / 2
    if single or style == "each" {
      if g.first or not single {
        place(top + left, dx: x, dy: ymid0 - REVMARK-H / 2, _rev-tri)
      }
    } else {
      // 連続行: 始まりの行に △、終わりの行まで縦線
      if g.first { place(top + left, dx: x, dy: ymid0 - REVMARK-H / 2, _rev-tri) }
      let bar-from = if g.first { ymid0 + REVMARK-H / 2 } else { g.y0 }
      place(top + left, dx: x + REVMARK-W / 2, dy: bar-from,
        line(start: (0mm, 0mm), end: (0mm, g.y1 - bar-from), stroke: REVMARK-BAR))
      if g.last {
        place(top + left, dx: x + REVMARK-W / 2 - 1mm, dy: g.y1,
          line(length: 2mm, stroke: REVMARK-BAR))
      }
    }
  }
}
