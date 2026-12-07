-- ============================================================
--  改訂マーク（△）の試作 第 2 版: 変更箇所の検出と印の差し込み
--  （docs/revision-mark-study.md §4.2・§6・§7）
--
--  **試作であり、テンプレートには組み込んでいない。**
--  design-doc.lua の 1 段目（prepare）の先頭から次のように呼んで試した:
--
--    if os.getenv('DDQ_REV_DUMP') then dofile(<このファイル>).dump(doc.blocks, os.getenv('DDQ_REV_DUMP')) end
--    if os.getenv('DDQ_REV_BASE') then doc = dofile(<このファイル>).mark(doc, os.getenv('DDQ_REV_BASE'), os.getenv('DDQ_REV_LOG')) end
--
--  dump: 基準版を Quarto に通したときの「葉ブロックの指紋列」（JSON 行）を書き出す
--  mark: 新版の葉ブロック列を基準版の指紋列と LCS で比べ、印（lib.typ の _rev-*）を差し込む
--
--  葉ブロック = 段落（Para/Plain）・見出し・表の行・コード・画像。
--  指紋 = 種別 + 空白を除いた文字列（画像はファイルの SHA-1）。
--
--  第 2 版で足したもの（2026-12-07 の回答と追加検証のため）:
--    - op: 追加（add）と変更（chg）を区別する。旧版の対になるブロックが似ていなければ追加とみなす
--    - g:  変わっていない内容を挟まずに続く変更（LCS の 1 つの塊）は同じグループにする
--    - keep: 変わっていない内容の連なりの始まりと終わりにも印を置く（全頁改訂・本頁追加の判定用）
--    - rep: 表の列見出し行（改ページのたびに繰り返される）は頁ごとに別の範囲にする
--    - 画像: 画像ファイルの中身（SHA-1）を指紋にし、差し替えを検出する。範囲は画像の上端〜下端
--    - 削除点: 削除だけの塊は、直後の要素に削除点の印を置く（段落以外にも置く）
-- ============================================================
local CONTAINER = { Emph = 1, Strong = 1, Span = 1, Link = 1, Quoted = 1, Strikeout = 1,
  Underline = 1, SmallCaps = 1, Superscript = 1, Subscript = 1, Cite = 1 }
local ATOMIC = { Code = 'text', Math = 'text', RawInline = 'text' }

local function chars_of_text(s)
  local out = {}
  for _, c in utf8.codes(s) do
    local ch = utf8.char(c)
    if not ch:match('^%s$') then out[#out + 1] = ch end
  end
  return out
end

local function inline_chars(inls, out)
  out = out or {}
  for _, x in ipairs(inls) do
    if x.t == 'Str' or ATOMIC[x.t] then
      for _, ch in ipairs(chars_of_text(x.text)) do out[#out + 1] = ch end
    elseif CONTAINER[x.t] then
      inline_chars(x.content, out)
    elseif x.t == 'Image' then
      inline_chars(x.caption, out)
    end
  end
  return out
end

-- ---- 印を置いてよい境目（第 1 版と同じ。§4.3）----
local function is_cjk_letter(ch)
  if not ch then return false end
  local c = utf8.codepoint(ch)
  return (c >= 0x3041 and c <= 0x3096) or (c >= 0x30A1 and c <= 0x30FA) or c == 0x30FC
      or (c >= 0x3400 and c <= 0x4DBF) or (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0xF900 and c <= 0xFAFF)
      or (c >= 0xFF10 and c <= 0xFF19) or (c >= 0xFF21 and c <= 0xFF3A) or (c >= 0xFF41 and c <= 0xFF5A)
end
local function is_latin(ch) return ch ~= nil and ch:match('^[%w]$') ~= nil end
local function boundary_info(inls)
  local chars, sp = {}, {}
  local function walk(xs)
    for _, x in ipairs(xs) do
      if x.t == 'Str' then
        for _, c in utf8.codes(x.text) do
          local ch = utf8.char(c)
          if ch:match('^%s$') then sp[#chars] = true else chars[#chars + 1] = ch end
        end
      elseif x.t == 'Space' or x.t == 'SoftBreak' or x.t == 'LineBreak' then sp[#chars] = true
      elseif ATOMIC[x.t] then
        sp[#chars] = sp[#chars] or 'atom'
        for _, ch in ipairs(chars_of_text(x.text)) do chars[#chars + 1] = ch end
        sp[#chars] = sp[#chars] or 'atom'
      elseif CONTAINER[x.t] then walk(x.content)
      elseif x.t == 'Image' then walk(x.caption) end
    end
  end
  walk(inls)
  return chars, sp
end
local function safe_at(chars, sp, i)
  local a, b = chars[i], chars[i + 1]
  if sp[i] == 'atom' then return false end
  if sp[i] then return (a == nil or is_latin(a)) and (b == nil or is_latin(b)) end
  if a == nil then return is_cjk_letter(b) or is_latin(b) end
  if b == nil then return is_cjk_letter(a) or is_latin(a) end
  return is_cjk_letter(a) and is_cjk_letter(b)
end
local function snap(chars, sp, s, e)
  local n = #chars
  local s2, e2
  for i = s, e do if safe_at(chars, sp, i) then s2 = i; break end end
  if not s2 then for i = s - 1, 0, -1 do if safe_at(chars, sp, i) then s2 = i; break end end end
  for i = e, s2 or s, -1 do if safe_at(chars, sp, i) then e2 = i; break end end
  if not e2 then for i = e + 1, n do if safe_at(chars, sp, i) then e2 = i; break end end end
  if not s2 or not e2 or e2 < s2 then return nil end
  return s2, e2
end
local function has_display_math(inls)
  for _, x in ipairs(inls) do
    if x.t == 'Math' and x.mathtype == 'DisplayMath' then return true end
  end
  return false
end
local function only_image(inls)
  local img
  for _, x in ipairs(inls) do
    if x.t == 'Image' then if img then return nil end; img = x
    elseif x.t ~= 'Space' and x.t ~= 'SoftBreak' then return nil end
  end
  return img
end

-- ---- 印（Typst のコード）----
local function q(s) return '"' .. s .. '"' end
local function opts(op, g, rep)
  local t = {}
  if op then t[#t + 1] = 'op: ' .. q(op) end
  if g then t[#t + 1] = 'g: ' .. q(g) end
  if rep then t[#t + 1] = 'rep: true' end
  return #t > 0 and (', ' .. table.concat(t, ', ')) or ''
end
local function RI(code) return pandoc.RawInline('typst', code) end
local function S(id, op, g, rep) return RI('#_rev-s(' .. q(id) .. opts(op, g, rep) .. ');') end
local function E(id, rep) return RI('#_rev-e(' .. q(id) .. opts(nil, nil, rep) .. ');') end
local function BS(id, op, g) return RI('#_rev-bs(' .. q(id) .. opts(op, g) .. ');') end
local function BE(id) return RI('#_rev-be(' .. q(id) .. ');') end
local function D(id, g) return RI('#_rev-d(' .. q(id) .. opts(nil, g) .. ');') end

-- 文字位置 [s, e)（0 始まり）に「始まり」「終わり」の印を置く
local function mark_inlines(inls, s, e, sm, em, st)
  local out = pandoc.Inlines({})
  for _, x in ipairs(inls) do
    if x.t == 'Str' then
      local buf = {}
      local function flush()
        if #buf > 0 then out:insert(pandoc.Str(table.concat(buf))); buf = {} end
      end
      for _, c in utf8.codes(x.text) do
        local ch = utf8.char(c)
        if not ch:match('^%s$') then
          if not st.sdone and st.pos == s then
            flush(); if sm then out:insert(sm) end; st.sdone = true
            if e == s then if em then out:insert(em) end; st.edone = true end
          end
          buf[#buf + 1] = ch
          st.pos = st.pos + 1
          if st.sdone and not st.edone and st.pos == e then flush(); if em then out:insert(em) end; st.edone = true end
        else
          buf[#buf + 1] = ch
        end
      end
      flush()
    elseif ATOMIC[x.t] then
      local n = #chars_of_text(x.text)
      if not st.sdone and st.pos + n > s then if sm then out:insert(sm) end; st.sdone = true end
      out:insert(x)
      st.pos = st.pos + n
      if st.sdone and not st.edone and st.pos >= e then if em then out:insert(em) end; st.edone = true end
    elseif CONTAINER[x.t] then
      x.content = mark_inlines(x.content, s, e, sm, em, st)
      out:insert(x)
    else
      out:insert(x)
    end
  end
  return out
end
local function mark_range(inls, s, e, sm, em)
  local st = { pos = 0, sdone = false, edone = false }
  local out = mark_inlines(inls, s, e, sm, em, st)
  if not st.sdone and sm then out:insert(sm) end
  if not st.edone and em then out:insert(em) end
  return out
end

-- ---- 葉ブロックの列 ----
local function cell_inlines(cell)
  for _, b in ipairs(cell.contents) do
    if b.t == 'Plain' or b.t == 'Para' then return b end
  end
end

local function file_sha1(src)
  local f = io.open(src, 'rb') or io.open((src:gsub('^/', '')), 'rb')
  if not f then return 'missing:' .. src end
  local s = f:read('a'); f:close()
  return pandoc.utils.sha1(s)
end

local function collect(blocks, out)
  for _, b in ipairs(blocks) do
    local t = b.t
    if t == 'Para' or t == 'Plain' then
      local img = only_image(b.content)
      if img then
        -- 画像だけの段落（図の本体）: 中身のハッシュで比べる（パスは採番で変わり得るので使わない）
        out[#out + 1] = { kind = 'I', chars = { file_sha1(img.src) }, el = b }
      else
        local ch = inline_chars(b.content)
        local s = table.concat(ch)
        if s ~= '' and not s:match('^<!%-%-quarto%-file%-metadata') then
          out[#out + 1] = { kind = 'P', chars = ch, el = b }
        end
      end
    elseif t == 'Header' then
      out[#out + 1] = { kind = 'H', chars = inline_chars(b.content), el = b }
    elseif t == 'CodeBlock' then
      out[#out + 1] = { kind = 'C', chars = chars_of_text(b.text), el = b }
    elseif t == 'RawBlock' then
      -- 様式の差し込み（Quarto の区切りなど）は比べない
    elseif t == 'BulletList' or t == 'OrderedList' then
      for _, item in ipairs(b.content) do collect(item, out) end
    elseif t == 'DefinitionList' then
      for _, it in ipairs(b.content) do
        out[#out + 1] = { kind = 'P', chars = inline_chars(it[1]), el = nil }
        for _, def in ipairs(it[2]) do collect(def, out) end
      end
    elseif t == 'Div' or t == 'BlockQuote' or t == 'Figure' then
      collect(b.content, out)
    elseif t == 'Table' then
      local function rows(rs, rep)
        for _, row in ipairs(rs) do
          local ch = {}
          for _, c in ipairs(row.cells) do
            local cs = inline_chars(pandoc.utils.blocks_to_inlines(c.contents))
            for _, x in ipairs(cs) do ch[#ch + 1] = x end
            ch[#ch + 1] = '\t'
          end
          out[#out + 1] = { kind = 'R', chars = ch, el = row, rep = rep }
        end
      end
      rows(b.head.rows, true)
      for _, body in ipairs(b.bodies) do rows(body.head, false); rows(body.body, false) end
      rows(b.foot.rows, false)
    elseif t == 'HorizontalRule' then
    else
      out[#out + 1] = { kind = t, chars = chars_of_text(pandoc.utils.stringify(b)), el = b }
    end
  end
  return out
end

local function key(u) return u.kind .. '\0' .. table.concat(u.chars) end

local function lcs_ops(a, b)
  local n, m = #a, #b
  local L = {}
  for i = 0, n do L[i] = {}; for j = 0, m do L[i][j] = 0 end end
  for i = n - 1, 0, -1 do
    for j = m - 1, 0, -1 do
      if a[i + 1].key == b[j + 1].key then L[i][j] = L[i + 1][j + 1] + 1
      else L[i][j] = math.max(L[i + 1][j], L[i][j + 1]) end
    end
  end
  local ops, i, j = {}, 0, 0
  while i < n or j < m do
    if i < n and j < m and a[i + 1].key == b[j + 1].key then ops[#ops + 1] = { '=', i + 1, j + 1 }; i = i + 1; j = j + 1
    elseif j < m and (i == n or L[i][j + 1] >= L[i + 1][j]) then ops[#ops + 1] = { '+', nil, j + 1 }; j = j + 1
    else ops[#ops + 1] = { '-', i + 1, nil }; i = i + 1 end
  end
  return ops
end

local function changed_span(old, new)
  local p = 0
  while p < #old and p < #new and old[p + 1] == new[p + 1] do p = p + 1 end
  local q2 = 0
  while q2 < #old - p and q2 < #new - p and old[#old - q2] == new[#new - q2] do q2 = q2 + 1 end
  return p, #new - q2
end

-- 似ているか（文字の 2-gram の Dice 係数）。旧版のブロックと対にするか（変更）、追加とみなすかの判定
local function similarity(a, b)
  if #a < 2 or #b < 2 then return (table.concat(a) == table.concat(b)) and 1 or 0 end
  local cnt, n = {}, 0
  for i = 1, #a - 1 do local k = a[i] .. a[i + 1]; cnt[k] = (cnt[k] or 0) + 1 end
  for i = 1, #b - 1 do
    local k = b[i] .. b[i + 1]
    if (cnt[k] or 0) > 0 then cnt[k] = cnt[k] - 1; n = n + 1 end
  end
  return 2 * n / ((#a - 1) + (#b - 1))
end
local PAIR_MIN = 0.3

local log = {}
local seq = 0
local function new_id(p) seq = seq + 1; return (p or 'r') .. seq end

-- ---- 印の置き方（要素の種類ごと）----
-- 範囲の始まり（sm）と終わり（em）をその要素に置く。which = 'both' | 'start' | 'end' | 'point'
-- 置けたら true
local function put(u, which, id, op, g)
  local rep = u.rep or nil
  if u.kind == 'P' and u.el then
    local inls = u.el.content
    local chars, sp = boundary_info(inls)
    local dm = has_display_math(inls)
    local function blockwise()
      if which ~= 'end' then inls:insert(1, (which == 'point') and BS(id, 'del', g) or BS(id, op, g)) end
      if which == 'both' or which == 'end' then inls:insert(BE(id)) end
      return true
    end
    if dm then return blockwise() end
    local s, e
    if which == 'start' or which == 'point' then s = snap(chars, sp, 0, 0); e = s
    elseif which == 'end' then e = select(2, snap(chars, sp, #chars, #chars)); s = e
    else s, e = snap(chars, sp, u.span and u.span[1] or 0, u.span and u.span[2] or #chars) end
    if not s then return blockwise() end
    local sm = (which == 'point') and D(id, g) or ((which ~= 'end') and S(id, op, g) or nil)
    local em = (which == 'both' or which == 'end') and E(id) or nil
    u.el.content = mark_range(inls, s, e, sm, em)
    return true
  elseif u.kind == 'I' and u.el then
    -- 画像だけの段落: 段落の前後に素の metadata（位置は画像の上端・下端になる）
    if which ~= 'end' then u.el.content:insert(1, (which == 'point') and BS(id, 'del', g) or BS(id, op, g)) end
    if which == 'both' or which == 'end' then u.el.content:insert(BE(id)) end
    return true
  elseif u.kind == 'H' then
    if which == 'end' then return false end
    local cur = u.el.attributes['ddq-rev-h']
    u.el.attributes['ddq-rev-h'] = (cur and (cur .. ';') or '') .. table.concat({ id, (which == 'point') and 'del' or op, g or '' }, '|')
    return true
  elseif u.kind == 'R' then
    -- 各セルの安全な最初・最後の境目に置く（セルの末尾の閉じ約物の後ろには置かない。§4.3）
    local done = false
    for ci, c in ipairs(u.el.cells) do
      local b = cell_inlines(c)
      if b then
        local chars, sp = boundary_info(b.content)
        local s2, e2 = snap(chars, sp, 0, #chars)
        if s2 then
          local sm, em
          if which == 'point' then if not done then sm = D(id, g) end
          else
            if which ~= 'end' then sm = S(id, op, g, rep) end
            if which ~= 'start' then em = E(id, rep) end
          end
          if sm or em then
            if which == 'point' or which == 'start' then e2 = s2 end
            if which == 'end' then s2 = e2 end
            b.content = mark_range(b.content, s2, e2, sm, em)
            done = true
          end
        end
      end
    end
    return done
  elseif u.el and u.el.attributes then
    -- コードなど: ブロックの前後に置く
    local cur = u.el.attributes['ddq-rev-b']
    local parts = { id, (which == 'point') and 'del' or op, g or '', which }
    u.el.attributes['ddq-rev-b'] = (cur and (cur .. ';') or '') .. table.concat(parts, '|')
    return true
  end
  return false
end

local function split_chars(s)
  local t = {}
  for _, c in utf8.codes(s) do t[#t + 1] = utf8.char(c) end
  return t
end

local function dump(blocks, path)
  local f = io.open(path, 'w')
  for _, u in ipairs(collect(blocks, {})) do
    f:write(pandoc.json.encode({ k = u.kind, s = table.concat(u.chars) }), '\n')
  end
  f:close()
end

local function mark(doc, base_path, log_path)
  local a = {}
  for line in io.lines(base_path) do
    local u = pandoc.json.decode(line)
    a[#a + 1] = { kind = u.k, chars = split_chars(u.s) }
  end
  local b = collect(doc.blocks, {})
  for _, u in ipairs(a) do u.key = key(u) end
  for _, u in ipairs(b) do u.key = key(u) end
  local ops = lcs_ops(a, b)

  -- 変わっていない内容の連なり（keep）: 最初と最後の「印を置ける」要素に keep の印。
  -- 表の列見出し行は頁ごとに繰り返されるので、連なりとは別に 1 行ずつ置く
  local function keep_run(units)
    local body = {}
    for _, u in ipairs(units) do
      if u.rep then
        local id = new_id('k')
        put(u, 'both', id, 'keep', nil)
      else
        body[#body + 1] = u
      end
    end
    if #body == 0 then return end
    local id = new_id('k')
    local si, ei
    for i = 1, #body do if put(body[i], (i == #body) and 'both' or 'start', id, 'keep', nil) then si = i; break end end
    if not si then return end
    if si < #body then
      for i = #body, si + 1, -1 do if put(body[i], 'end', id, 'keep', nil) then ei = i; break end end
    end
  end

  local k, hunk = 1, 0
  while k <= #ops do
    if ops[k][1] == '=' then
      local run = {}
      while k <= #ops and ops[k][1] == '=' do run[#run + 1] = b[ops[k][3]]; k = k + 1 end
      keep_run(run)
    else
      hunk = hunk + 1
      local g = 'g' .. hunk
      local dels, adds = {}, {}
      while k <= #ops and ops[k][1] ~= '=' do
        if ops[k][1] == '-' then dels[#dels + 1] = a[ops[k][2]] else adds[#adds + 1] = b[ops[k][3]] end
        k = k + 1
      end
      if #adds == 0 then
        -- 削除だけ: 直後の要素に削除点（無ければ付けない）
        local nxt = ops[k] and b[ops[k][3]]
        if nxt then
          local id = new_id('d')
          nxt.pending_point = { id = id, g = g }
          log[#log + 1] = { id = id, g = g, op = 'deleted', count = #dels,
                            text = table.concat(dels[1].chars):sub(1, 60) }
        end
      else
        local pool = {}
        for _, d in ipairs(dels) do pool[d.kind] = pool[d.kind] or {}; table.insert(pool[d.kind], d) end
        for _, u in ipairs(adds) do
          -- 同じ種類で、似ている旧ブロックがあれば「変更」として対にする
          local old, best = nil, PAIR_MIN
          for qi, d in ipairs(pool[u.kind] or {}) do
            local sim = (u.kind == 'I') and 1 or similarity(d.chars, u.chars)
            if sim >= best then old, best = qi, sim end
          end
          if old then old = table.remove(pool[u.kind], old) end
          local id = new_id('r')
          local op = old and 'chg' or 'add'
          if u.kind == 'P' and old then u.span = { changed_span(old.chars, u.chars) } end
          -- 列見出し行は頁ごとに繰り返されるので、本文の行とはグループを分ける
          put(u, 'both', id, op, u.rep and ('h' .. id) or g)
          log[#log + 1] = { id = id, g = g, kind = u.kind, op = op,
                            text = table.concat(u.chars):sub(1, 60) }
        end
      end
    end
  end
  -- 削除点は keep の印を置いた後に置く（同じ要素に両方が付くことがある）
  for _, u in ipairs(b) do
    if u.pending_point then put(u, 'point', u.pending_point.id, 'del', u.pending_point.g) end
  end

  doc = doc:walk({
    Blocks = function(blocks)
      local out = pandoc.Blocks({})
      for _, blk in ipairs(blocks) do
        local at = blk.attributes
        local bspec = at and at['ddq-rev-b']
        local hspec = at and at['ddq-rev-h']
        local after = {}
        if bspec then
          at['ddq-rev-b'] = nil
          for spec in bspec:gmatch('[^;]+') do
            local id, op, g, which = spec:match('^([^|]*)|([^|]*)|([^|]*)|([^|]*)$')
            g = (g ~= '') and g or nil
            if which ~= 'end' then out:insert(pandoc.RawBlock('typst', '#_rev-bs(' .. q(id) .. opts(op, g) .. ')')) end
            if which == 'both' or which == 'end' then after[#after + 1] = pandoc.RawBlock('typst', '#_rev-be(' .. q(id) .. ')') end
          end
        end
        out:insert(blk)
        if hspec then
          at['ddq-rev-h'] = nil
          for spec in hspec:gmatch('[^;]+') do
            local id, op, g = spec:match('^([^|]*)|([^|]*)|([^|]*)$')
            g = (g ~= '') and g or nil
            out:insert(pandoc.RawBlock('typst', '#_rev-h(' .. q(id) .. ', ' .. q(blk.identifier) .. opts(op, g) .. ')'))
          end
        end
        for _, x in ipairs(after) do out:insert(x) end
      end
      return out
    end,
  })
  if log_path then
    local f = io.open(log_path, 'w')
    for _, e in ipairs(log) do f:write(pandoc.json.encode(e), '\n') end
    f:close()
  end
  return doc
end

return { dump = dump, mark = mark }
