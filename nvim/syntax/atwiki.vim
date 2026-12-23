" アットウィキモード https://w.atwiki.jp/guide/pages/3078.html
if exists('b:current_syntax')
  finish
endif

syntax sync fromstart
syntax cluster atwikiInline contains=atwikiLink,atwikiURL,atwikiPlugin,atwikiEntity,atwikiBold,atwikiItalic,atwikiStrike,atwikiInlineComment

syntax match atwikiHeading /^\*\{1,5}\%(\*\)\@!.*$/ contains=@atwikiInline
syntax match atwikiList /^[-+]\+/
syntax match atwikiRule /^-\{4,}\s*$/
syntax match atwikiQuote /^>\+.*$/ contains=@atwikiInline
syntax match atwikiTerm /^:[^|]\+|/
syntax match atwikiPre /^ .*$/
syntax match atwikiComment +^//.*$+

" 表の中だけで区切り、見出しセル、書式を解釈する。
syntax match atwikiTable /^|.*$/ transparent contains=atwikiPipe,@atwikiInline
syntax match atwikiHeader /^|.*|h$/ contains=atwikiPipe,@atwikiInline
syntax match atwikiPipe /|/ contained nextgroup=atwikiHeader,atwikiCellStyle,atwikiMerge
syntax match atwikiHeader /\~[^|]\+/ contained contains=@atwikiInline,atwikiCellStyle
syntax match atwikiMerge /[>~]\s*\ze|/ contained
syntax match atwikiCellStyle /\%(LEFT\|CENTER\|RIGHT\|TOP\|MIDDLE\|BOTTOM\|\%(SIZE\|COLOR\|BGCOLOR\)([^|)]*)\):/ contained nextgroup=atwikiCellStyle

" [[表示名>ページ]] と [[表示名>>URL]] のリンク先を区別する。
syntax region atwikiLink matchgroup=atwikiDelimiter start=/\[\[/ end=/\]\]/ oneline contains=atwikiTarget
syntax match atwikiTarget />[^]]\+\ze\]\]/ contained
syntax match atwikiURL "https\?://[a-zA-Z0-9_./~?#%=&:!@+$,;-]\+"
syntax match atwikiEntity /&\%(\w\+\|#\d\+\|#x\x\+\);/

" # は行頭のみ。& の本体は同じ行で閉じ、内側にもプラグインを書ける。
syntax match atwikiBlock /^#\a\w*/ nextgroup=atwikiBlockArgs,atwikiBlockBody
syntax match atwikiPlugin /&\a\w*\ze[({]/ nextgroup=atwikiArgs,atwikiBody
syntax region atwikiBlockArgs matchgroup=atwikiDelimiter start=/(/ end=/)/ contained oneline nextgroup=atwikiBlockBody
syntax region atwikiArgs matchgroup=atwikiDelimiter start=/(/ end=/)/ contained oneline nextgroup=atwikiBody
syntax region atwikiBlockBody matchgroup=atwikiDelimiter start=/{/ end=/}/ contained contains=@atwikiInline
syntax region atwikiBody matchgroup=atwikiDelimiter start=/{/ end=/}/ contained oneline contains=@atwikiInline

syntax region atwikiBold matchgroup=atwikiDelimiter start=/''/ end=/''/ oneline contains=@atwikiInline
syntax region atwikiItalic matchgroup=atwikiDelimiter start=/'''/ end=/'''/ oneline contains=@atwikiInline
syntax region atwikiStrike matchgroup=atwikiDelimiter start=/%%/ end=/%%/ oneline contains=@atwikiInline
syntax region atwikiBold matchgroup=atwikiPlugin start=/&bold\%(()\)\?{/ end=/}/ oneline contains=@atwikiInline
syntax region atwikiItalic matchgroup=atwikiPlugin start=/&italic\%(()\)\?{/ end=/}/ oneline contains=@atwikiInline
syntax region atwikiStrike matchgroup=atwikiPlugin start=/&del\%(()\)\?{/ end=/}/ oneline contains=@atwikiInline
syntax region atwikiInlineComment start=/&co\%(()\)\?{/ end=/}/ oneline
syntax region atwikiComment start=/^#co\%(()\)\?{/ end=/}/
syntax region atwikiComment start=/^#co\%(()\)\?{{/ end=/}}/

" #region は月と各回のように入れ子になる。
syntax region atwikiRegion transparent fold contains=TOP
      \ matchgroup=atwikiRegionTitle start=/^#region\>\%(([^)]*)\)\?/
      \ matchgroup=atwikiRegionEnd end=/^#endregion\>\%(()\)\?/

highlight default link atwikiHeading Title
highlight default link atwikiList Special
highlight default link atwikiRule Special
highlight default link atwikiQuote String
highlight default link atwikiTerm Identifier
highlight default link atwikiPre String
highlight default link atwikiComment Comment
highlight default link atwikiInlineComment Comment
highlight default link atwikiPipe Delimiter
highlight default link atwikiHeader Title
highlight default link atwikiCellStyle Type
highlight default link atwikiMerge Special
highlight default link atwikiLink Underlined
highlight default link atwikiTarget Comment
highlight default link atwikiURL Underlined
highlight default link atwikiEntity SpecialChar
highlight default link atwikiBlock PreProc
highlight default link atwikiPlugin Function
highlight default link atwikiArgs String
highlight default link atwikiBlockArgs String
highlight default link atwikiDelimiter Delimiter
highlight default link atwikiBold @markup.strong
highlight default link atwikiItalic @markup.italic
highlight default link atwikiStrike @markup.strikethrough
highlight default link atwikiRegionTitle Title
highlight default link atwikiRegionEnd Comment

let b:current_syntax = 'atwiki'
