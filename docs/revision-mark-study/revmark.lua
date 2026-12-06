-- ============================================================
--  改訂記号（△）の試作: 変更箇所の検出と印の差し込み（docs/revision-mark-study.md §4.2）
--
--  **試作であり、テンプレートには組み込んでいない。** 検証に使った形のまま残す。
--  design-doc.lua の 1 段目（prepare）から次のように呼んで試した:
--
--    if os.getenv('DDQ_REV_DUMP') then dofile(<このファイル>).dump(doc.blocks, os.getenv('DDQ_REV_DUMP')) end
--    if os.getenv('DDQ_REV_BASE') then doc = dofile(<このファイル>).mark(doc, os.getenv('DDQ_REV_BASE'), os.getenv('DDQ_REV_LOG')) end
--
--  dump: 基準版を Quarto に通したときの「葉ブロックの指紋列」（JSON 行）を書き出す
--  mark: 新版の葉ブロック列を基準版の指紋列と LCS で比べ、変わった所に印（lib.typ の
--        _rev-s / _rev-e / _rev-bs / _rev-be / _rev-h）を差し込む
--
--  葉ブロック = 段落（Para/Plain）・見出し・表の行・コード。指紋 = 種別 + 空白を除いた文字列。
--  空白・改行の違い（原稿の折り返し直し）と、紙面に出ない属性の違いは変更にならない。
-- ============================================================
local CONTAINER = { Emph = 1, Strong = 1, Span = 1, Link = 1, Quoted = 1, Strikeout = 1,
  Underline = 1, SmallCaps = 1, Superscript = 1, Subscript = 1, Cite = 1 }
local ATOMIC = { Code = 'text', Math = 'text', RawInline = 'text' }

-- 比較用の文字モデル: 空白・改行は数えない（ソースの折り返し位置の違いを変更と見なさない）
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
    if x.t == 'Str' then
      for _, ch in ipairs(chars_of_text(x.text)) do out[#out + 1] = ch end
    elseif ATOMIC[x.t] then
      for _, ch in ipairs(chars_of_text(x.text)) do out[#out + 1] = ch end
    elseif CONTAINER[x.t] then
      inline_chars(x.content, out)
    elseif x.t == 'Image' then
      inline_chars(x.caption, out)
    end
  end
  return out
end


-- ---- 印を置いてよい境目（組版を変えない位置）----
-- 試作で実測: 幅 0 の box でも、(1) 約物どうしの間（「）|。」）、(2) 行頭の開き括弧の前・行末の
-- 閉じ約物の後ろ、(3) 和文と欧文の境目（自動の和欧間スペースが消える）、(4) 原稿の改行（SoftBreak）
-- の隣（和文間の改行は詰められるが、印を挟むと空白になる）に置くと、行の幅が変わる。
-- そこで「かな・漢字どうしの間（改行を挟まない）」か「欧文の空白の位置」にだけ置く。
local function is_cjk_letter(ch)
  if not ch then return false end
  local c = utf8.codepoint(ch)
  return (c >= 0x3041 and c <= 0x3096) or (c >= 0x30A1 and c <= 0x30FA) or c == 0x30FC
      or (c >= 0x3400 and c <= 0x4DBF) or (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0xF900 and c <= 0xFAFF)
      or (c >= 0xFF10 and c <= 0xFF19) or (c >= 0xFF21 and c <= 0xFF3A) or (c >= 0xFF41 and c <= 0xFF5A)
end
local function is_latin(ch)
  return ch ~= nil and ch:match('^[%w]$') ~= nil
end
-- chars と、各境目 i（chars[i] と chars[i+1] の間）に空白があったか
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
-- 範囲 [s, e) を安全な境目に寄せる。見つからなければ nil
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
local function BS(id) return pandoc.RawInline('typst', '#_rev-bs("' .. id .. '");') end
local function BE(id) return pandoc.RawInline('typst', '#_rev-be("' .. id .. '");') end

local function S(id) return pandoc.RawInline('typst', '#_rev-s("' .. id .. '");') end
local function E(id) return pandoc.RawInline('typst', '#_rev-e("' .. id .. '");') end

-- 文字位置 [s, e)（0 始まり）を印で挟む。e == s なら同じ位置に s/e（削除点）
local function mark_inlines(inls, s, e, id, st)
  local out = pandoc.Inlines({})
  local function at_pos()
    if not st.sdone and st.pos == s then
      out:insert(S(id)); st.sdone = true
      if e == s then out:insert(E(id)); st.edone = true end
    end
  end
  for _, x in ipairs(inls) do
    if x.t == 'Str' then
      local buf = {}
      local function flush()
        if #buf > 0 then out:insert(pandoc.Str(table.concat(buf))); buf = {} end
      end
      for _, c in utf8.codes(x.text) do
        local ch = utf8.char(c)
        if not ch:match('^%s$') then
          if not st.sdone and st.pos == s then flush(); at_pos() end
          buf[#buf + 1] = ch
          st.pos = st.pos + 1
          if st.sdone and not st.edone and st.pos == e then flush(); out:insert(E(id)); st.edone = true end
        else
          buf[#buf + 1] = ch
        end
      end
      flush()
    elseif ATOMIC[x.t] then
      local n = #chars_of_text(x.text)
      if not st.sdone and st.pos + n > s then out:insert(S(id)); st.sdone = true end
      out:insert(x)
      st.pos = st.pos + n
      if st.sdone and not st.edone and st.pos >= e then out:insert(E(id)); st.edone = true end
    elseif CONTAINER[x.t] then
      x.content = mark_inlines(x.content, s, e, id, st)
      out:insert(x)
    else
      out:insert(x)
    end
  end
  return out
end

local function mark_range(inls, s, e, id)
  local st = { pos = 0, sdone = false, edone = false }
  local out = mark_inlines(inls, s, e, id, st)
  if not st.sdone then out:insert(S(id)) end
  if not st.edone then out:insert(E(id)) end
  return out
end

-- ---- 葉ブロックの列 ----
local function cell_inlines(cell)
  -- セルの最初の Plain/Para（無ければ nil）
  for _, b in ipairs(cell.contents) do
    if b.t == 'Plain' or b.t == 'Para' then return b end
  end
end

local function collect(blocks, out)
  for _, b in ipairs(blocks) do
    local t = b.t
    if t == 'Para' or t == 'Plain' then
      local ch = inline_chars(b.content)
      local s = table.concat(ch)
      if s ~= '' and not s:match('^<!%-%-quarto%-file%-metadata') then
        out[#out + 1] = { kind = 'P', chars = ch, el = b }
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
      local function rows(rs)
        for _, row in ipairs(rs) do
          local ch = {}
          for _, c in ipairs(row.cells) do
            local cs = inline_chars(pandoc.utils.blocks_to_inlines(c.contents))
            for _, x in ipairs(cs) do ch[#ch + 1] = x end
            ch[#ch + 1] = '\t'          -- セルの区切り（列の入れ替わりを検出するため）
          end
          out[#out + 1] = { kind = 'R', chars = ch, el = row }
        end
      end
      rows(b.head.rows)
      for _, body in ipairs(b.bodies) do rows(body.head); rows(body.body) end
      rows(b.foot.rows)
    elseif t == 'HorizontalRule' then
      -- 内容を持たない
    else
      out[#out + 1] = { kind = t, chars = chars_of_text(pandoc.utils.stringify(b)), el = b }
    end
  end
  return out
end

local function key(u) return u.kind .. '\0' .. table.concat(u.chars) end

-- ---- LCS（ブロック列）----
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

-- 文字列（文字配列）の共通接頭辞・接尾辞から、新版で変わった範囲 [s, e) を出す
local function changed_span(old, new)
  local p = 0
  while p < #old and p < #new and old[p + 1] == new[p + 1] do p = p + 1 end
  local q = 0
  while q < #old - p and q < #new - p and old[#old - q] == new[#new - q] do q = q + 1 end
  return p, #new - q
end

local log = {}
local seq = 0
local function new_id() seq = seq + 1; return 'r' .. seq end

local function apply_mark(u, old)
  local id = new_id()
  local entry = { id = id, kind = u.kind, op = old and 'changed' or 'added',
                  text = table.concat(u.chars):sub(1, 60) }
  if u.kind == 'P' and u.el then
    local s, e = 0, #u.chars
    if old then s, e = changed_span(old.chars, u.chars) end
    local chars, sp = boundary_info(u.el.content)
    local s2, e2 = nil, nil
    if not has_display_math(u.el.content) then s2, e2 = snap(chars, sp, s, e) end
    if s2 then
      u.el.content = mark_range(u.el.content, s2, e2, id)
      entry.span = { s2, e2 }
    else
      -- 安全な境目が無い・ディスプレイ数式を含む: 段落の前後に素の metadata（段落の外に付く）
      u.el.content:insert(1, BS(id)); u.el.content:insert(BE(id))
      entry.span = 'block'
    end
  elseif u.kind == 'H' then
    u.el.attributes['ddq-rev-h'] = id
  elseif u.kind == 'R' then
    -- 各セルの安全な最初・最後の境目に s/e を置く（始まり＝最も前の s、終わり＝最も後ろの e）。
    -- セルの末尾が閉じ約物（「配分（秒）」）だと、そこに置くだけで列の自動幅が変わる（実測）。
    for _, c in ipairs(u.el.cells) do
      local b = cell_inlines(c)
      if b then
        local chars, sp = boundary_info(b.content)
        local s2, e2 = snap(chars, sp, 0, #chars)
        if s2 then b.content = mark_range(b.content, s2, e2, id) end
      end
    end
  else
    if u.el and u.el.attributes then u.el.attributes['ddq-rev-b'] = id end
  end
  log[#log + 1] = entry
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
  local k = 1
  while k <= #ops do
    if ops[k][1] == '=' then k = k + 1
    else
      local dels, adds = {}, {}
      while k <= #ops and ops[k][1] ~= '=' do
        if ops[k][1] == '-' then dels[#dels + 1] = a[ops[k][2]] else adds[#adds + 1] = b[ops[k][3]] end
        k = k + 1
      end
      if #adds == 0 then
        local nxt = ops[k] and b[ops[k][3]]
        -- 消えただけ: 直後の段落の最初の安全な境目に「削除点」の印（s と e が同じ位置）。
        -- 記法（削除をどう示すか）は未定。直後が段落でなければ印を付けない（試作の簡略化）
        if nxt and nxt.kind == 'P' and nxt.el then
          local id = new_id()
          local chars, sp = boundary_info(nxt.el.content)
          local s0 = snap(chars, sp, 0, 0)
          if s0 then
            nxt.el.content = mark_range(nxt.el.content, s0, s0, id)
            log[#log + 1] = { id = id, op = 'deleted', count = #dels }
          end
        end
      else
        local pool = {}
        for _, d in ipairs(dels) do pool[d.kind] = pool[d.kind] or {}; table.insert(pool[d.kind], d) end
        for _, u in ipairs(adds) do
          local q = pool[u.kind]
          apply_mark(u, q and table.remove(q, 1) or nil)
        end
      end
    end
  end
  doc = doc:walk({
    Blocks = function(blocks)
      local out = pandoc.Blocks({})
      for _, blk in ipairs(blocks) do
        local at = blk.attributes
        local bid = at and at['ddq-rev-b']
        local hid = at and at['ddq-rev-h']
        if bid then at['ddq-rev-b'] = nil; out:insert(pandoc.RawBlock('typst', '#_rev-bs("' .. bid .. '")')) end
        if hid then at['ddq-rev-h'] = nil end
        out:insert(blk)
        if hid then out:insert(pandoc.RawBlock('typst', '#_rev-h("' .. hid .. '", "' .. blk.identifier .. '")')) end
        if bid then out:insert(pandoc.RawBlock('typst', '#_rev-be("' .. bid .. '")')) end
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
