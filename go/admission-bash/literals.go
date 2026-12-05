package main

// The awk programs' literal regexes, hand-translated (BWK awk: ERE over bytes; these are all ASCII-class patterns, so
// a UTF-8 rune or an invalid byte falls on the same side of every class as each of its bytes does).

import "regexp"

var (
	reIsredir      = regexp.MustCompile(`^(&?[0-9]*>>?[|!]?&?[0-9]?|<|<<)$`)
	reIsredirop    = regexp.MustCompile(`^(&?[0-9]*>>?[&|!]?[0-9]*|<|<<|<<<|[0-9]*>&[0-9]*)$`)
	reIswrapper    = regexp.MustCompile(`^([a-zA-Z0-9_.~/-]*/)?(sudo|doas|g?env|command|builtin|exec|g?nohup|g?stdbuf|g?nice|ionice|setsid|caffeinate|time|g?timeout|g?xargs|parallel|arch|script|gcx|busybox|toybox)$`)
	reIsassign     = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*=`)
	reEnvS         = regexp.MustCompile(`^-[a-zA-Z]*S$`)
	reDupOp        = regexp.MustCompile(`^[0-9]*[<>]&[0-9]+$`)
	reIfsBrace     = regexp.MustCompile(`^[$][{]IFS(:[0-9]+(:[0-9]+)?|[%#][%#]?[^}]*)?[}]`)
	reIsinterp     = regexp.MustCompile(`^([a-zA-Z0-9_./-]*/)?(sh|bash|zsh|ksh|dash|ash|busybox|fish|csh|tcsh)$`)
	reIscodeflag   = regexp.MustCompile(`^(-[a-zA-Z]*c|--command)$`)
	reFishGlued    = regexp.MustCompile(`(?s)^-[a-bd-zA-Z]*c.`)
	reIsenvsplit   = regexp.MustCompile(`(?s)^(-[a-zA-Z]*S|--split-string(=.*)?)$`)
	reIsenv        = regexp.MustCompile(`^([a-zA-Z0-9_.~/-]*/)?g?env$`)
	reBraceClass   = regexp.MustCompile(`^[~A-Za-z0-9_./+,{}@-]+$`)
	reFindValPrim  = regexp.MustCompile(`^-(name|iname|path|ipath|wholename|iwholename|regex|iregex|lname|ilname|type|xtype|perm|size|user|group|uid|gid|links|inum|samefile|newer|anewer|cnewer|newer[a-z][a-z]|mtime|atime|ctime|mmin|amin|cmin|used|fstype|maxdepth|mindepth|printf|fprintf|fprint|fls|D|O)$`)
	reFindLeadOpt  = regexp.MustCompile(`^-[HLPEXdsx]+$`)
	reFindO        = regexp.MustCompile(`^-O[0-9]*$`)
	reFishCmd      = regexp.MustCompile(`(^|/)fish$`)
	reDashLetters  = regexp.MustCompile(`^-[a-zA-Z]+$`)
	reEvalEcho     = regexp.MustCompile(`^[\t\n\v\f\r ]*(echo|printf)[\t\n\v\f\r ]+[^\t\n\v\f\r ]`)
	reEvalWord     = regexp.MustCompile(`[A-Za-z0-9_.~/-]`)
	reDollarParen  = regexp.MustCompile(`\$\([^)]*\)`)
	reBacktickPair = regexp.MustCompile("`[^`]*`")
	reCurTokRedir  = regexp.MustCompile(`>>?\|?&?$`)
)
