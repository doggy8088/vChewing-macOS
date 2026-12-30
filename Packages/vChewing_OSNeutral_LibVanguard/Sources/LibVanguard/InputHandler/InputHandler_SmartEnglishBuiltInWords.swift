// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// MARK: - 智慧中英輸入自動切換：內建英文單字清單

/// 智慧中英自動切換的內建英文單字清單：輸入鍵序列（整段）恰好拼成其中之一時立即轉英。
///
/// 收錄原則（以大千排列逐字模擬輸入、以 `SmartEnglishTrailAnalyzer` 判定）：
/// - 主體：英文詞頻前 1000 名（google-10000-english，USA、不含粗話）中長度 ≥ 3、
///   違規 ≥ 2 次（與注音輸入順序完全不相干）、且預設門檻 5 之下打完整字都不會因連續誤鍵自動轉英者。
///   違規 0–1 次者（按鍵順序即為或近似合理注音，例如 `top` ＝ ㄔㄟ→ㄣ）原則上不收，以免攔截正常中文；
///   打字途中即會因連續誤鍵自動轉英者亦不收（收了也輪不到觸發）。
/// - 常見三字元技術詞彙（CLI 指令、開發工具、程式語言、協定與格式）、常用開發詞彙（含 `docs`）與
///   常見英語三字元字根／前綴，且在大千排列下長度 ≥ 3、違規 ≥ 2 次、避開常見中文輸入順序者。
/// - 另收少數經使用者指定的常用詞彙與技術字根（含 `vpn`、`zoo`、`cal`、`tea` 及 `asp`、`oll`、`nvm`、
///   `cur`、`cms`、`cd4`、`kil`、`cla`、`ope` 等特例，以及 `build` 的前綴 `bui` 和 Facebook 的前綴 `fa`）。
///
/// 衛生約束：
/// - 只收小寫 ASCII 英數字元（Shift 大小寫開頭詞如 `Docs` 由觸發層合併大寫前綴後以小寫查表）。
/// - 清單中不得存在重複條目，亦不得存在被清單內更短前綴遮蔽的不可達條目（例如已有 `act` 則不收 `action`）。
/// - 僅在大千排列（`.ofDachen`）下套用本清單；使用者自訂詞彙則不受排列限制。
enum SmartEnglishBuiltInWords {
  /// 原始內建單字陣列（供測試驗證無重複字面量與無前綴遮蔽）。
  static let allEntries: [String] = [
    // 英文詞頻前 1000 名之中、與注音輸入順序完全不相干且無前綴遮蔽者（依詞頻排序）。
    "the", "and", "for", "you", "not", "are", "from", "have", "new", "was", "home", "can", "about", "has", "but",
    "our", "one", "may", "out", "use", "any", "see", "only", "his", "web", "now", "get", "online", "first", "been",
    "how", "its", "date", "back", "people", "had", "list", "name", "just", "over", "day", "two", "next", "last",
    "most", "music", "buy", "data", "should", "post", "her", "city", "add", "policy", "number", "please", "support",
    "after", "best", "jan", "good", "well", "books", "high", "school", "each", "she", "group", "need", "said", "does",
    "set", "mail", "map", "life", "know", "way", "could", "item", "ebay", "must", "made", "report", "off", "details",
    "before", "did", "type", "local", "those", "car", "take", "phone", "dvd", "long", "show", "even", "black",
    "check", "being", "much", "own", "found", "sports", "house", "both", "photo", "game", "down", "place", "end",
    "him", "per", "big", "law", "size", "art", "guide", "board", "location", "rate", "during", "usa", "level", "love",
    "john", "main", "hours", "why", "quality", "low", "reply", "college", "value", "man", "jobs", "food", "sale",
    "room", "too", "point", "men", "west", "left", "select", "gay", "week", "live", "large", "air", "plan", "human",
    "yes", "hot", "cost", "say", "july", "going", "dec", "san", "again", "play", "looking", "topic", "tax", "below",
    "got", "login", "let", "legal", "above", "act", "red", "give", "social", "quote", "sell", "options", "key",
    "body", "field", "few", "east", "age", "club", "road", "night", "hard", "oct", "pay", "four", "poker", "browse",
    "court", "always", "audio", "light", "war", "nov", "blue", "easy", "files", "china", "might", "yet", "major",
    "future", "space", "hand", "sun", "london", "rss", "child", "keep", "enter", "million", "baby", "run", "net",
    "popular", "film", "put", "try", "radio", "cell", "color", "self", "council", "once", "sure", "tell", "able",
    "fun", "close", "drive", "feb", "short", "lot", "display", "means", "daily", "beach", "five", "upon", "mar",
    "done", "pro", "front", "aug", "ever", "early", "miles", "apr", "rules", "adult", "cheap", "kids", "true", "else",
    "europe", "bad", "plus", "auto", "cover", "edit", "global", "meet", "often", "amount", "feel", "bank", "deals",
    "james", "choose", "jun", "girl", "toys", "clear", "golf", "loan", "position", "half", "florida", "quick", "none",
    "paul", "lake", "whole", "annual", "basic", "sony", "google", "fire", "holiday", "chat", "along", "among",
    "death", "speed", "loss", "brand", "bit", "yellow", "political", "base", "near", "japan", "doing", "shoes",
    "entry",
    // 常見三字元技術詞彙與英語字根（大千排列下違規 ≥ 2 次，避開常見中文輸入順序）。
    "abc", "adb", "aes", "agy", "amd", "ant", "aot", "arc", "arg", "arp", "arr", "asc", "ash", "ast", "asy", "awa",
    "aws", "bat", "bin", "bom", "brc", "brk", "brw", "bsd", "bsh", "bun", "bzl", "cad", "cas", "cat", "cc1", "cc2",
    "cdn", "cfg", "cgi", "chm", "chr", "clj", "cmd", "cnt", "cod", "com", "cpu", "crd", "crg", "crl", "crn", "crt",
    "csh", "css", "cst", "csv", "cut", "cvs", "dav", "deb", "def", "den", "dev", "dhc", "dic", "dif", "dig", "dir",
    "div", "dkr", "dmg", "dnf", "dns", "dom", "dot", "drv", "dst", "dtr", "ech", "ecs", "edg", "efi", "elf", "elm",
    "ema", "enu", "env", "eof", "erb", "erl", "err", "etc", "eth", "evt", "exa", "exc", "exe", "exp", "ext", "eza",
    "fed", "fet", "ffi", "fig", "fin", "flr", "fmt", "fnc", "fre", "fsh", "fzf", "gcc", "gdb", "gem", "gen", "ghq",
    "gid", "gif", "git", "gnu", "gor", "gpu", "grd", "gre", "grp", "hdd", "hdr", "hea", "hex", "htm", "hto", "hts",
    "hub", "iam", "icm", "ide", "idx", "ifc", "img", "inc", "ind", "inf", "ing", "ini", "ins", "int", "iss", "itr",
    "itm", "jar", "jav", "jdk", "jet", "jre", "jrn", "jsn", "jsx", "jwt", "kaf", "ker", "kms", "ksh", "kvm", "lam",
    "lan", "lat", "ldd", "lea", "len", "les", "lex", "lib", "lic", "lim", "lin", "lit", "lld", "llm", "llv", "lsc",
    "lsh", "lst", "lsu", "lua", "lvm", "lxc", "lz4", "mac", "mak", "mal", "mat", "max", "mbr", "mcp", "md5", "mdb",
    "med", "mem", "mes", "met", "mic", "mid", "min", "mit", "mkd", "mlx", "mnt", "mob", "mod", "mon", "mor", "mov",
    "mrg", "msg", "msi", "msy", "mtd", "mtl", "mtr", "mtu", "mut", "mvc", "mvn", "nan", "nas", "nat", "nav", "nev",
    "nfs", "ngi", "nim", "nin", "nod", "nor", "npm", "npu", "npx", "nxt", "oat", "obj", "oci", "ocm", "ocr", "oem",
    "oid", "onx", "oom", "ord", "org", "ori", "orm", "osx", "ota", "ovr", "pac", "pad", "pag", "pam", "pan", "par",
    "pas", "pat", "pci", "pcm", "pdf", "pem", "pen", "pet", "pfs", "pgp", "php", "pic", "pid", "pin", "png", "pnp",
    "pnx", "pod", "por", "pow", "ppa", "ppp", "ppt", "pra", "prb", "prc", "prd", "pre", "prf", "prg", "pri", "prj",
    "prn", "prt", "prv", "psd", "psh", "pst", "psw", "ptr", "pty", "pub", "pur", "pus", "pvc", "pwd", "pxe", "pyc",
    "pyd", "pyi", "pyt", "qem", "ram", "ran", "rar", "raw", "rdb", "rdf", "rds", "rea", "reb", "rec", "ref", "reg",
    "rem", "ren", "req", "res", "ret", "rev", "rgb", "rig", "ris", "rmd", "rnd", "rom", "rot", "rou", "row", "rsa",
    "rst", "rtc", "rtf", "rtm", "rts", "rtt", "rub", "rwx", "saf", "sam", "sar", "sat", "sav", "sax", "sbt", "scm",
    "scn", "scr", "sec", "sed", "seg", "sem", "sen", "seq", "ser", "sev", "sft", "sfx", "sha", "shd", "shi", "shm",
    "sid", "sig", "sim", "sin", "sit", "sma", "smb", "smc", "snd", "sni", "sof", "som", "sor", "sou", "spm", "sqr",
    "src", "srt", "srv", "ssd", "sse", "ssh", "ssr", "sta", "std", "ste", "stg", "sti", "sto", "str", "stu", "sty",
    "sub", "suc", "svc", "svg", "svn", "swc", "swf", "swp", "sym", "syn", "sys", "tab", "tag", "tan", "tar", "tec",
    "tee", "tem", "ten", "ter", "tes", "tex", "tgz", "tha", "thi", "thr", "tic", "tid", "tif", "tim", "tit", "tlm",
    "tod", "tom", "tor", "tot", "tow", "tpu", "tra", "trc", "tre", "tri", "trn", "tsh", "tsv", "tsx", "ttf", "tty",
    "txt", "uat", "ubt", "udl", "udp", "uid", "und", "uni", "unq", "unt", "unx", "unz", "upd", "upg", "urb", "urg",
    "uri", "urn", "usb", "usd", "usi", "usr", "usu", "utc", "utf", "utp", "uvx", "vac", "vag", "var", "vba", "vbs",
    "vcs", "vec", "ven", "ver", "vga", "vhd", "vic", "vid", "vie", "vim", "vir", "vis", "vit", "vll", "vmw", "vnc",
    "vod", "vsc", "waf", "wan", "wat", "wav", "wea", "wei", "wer", "wha", "whe", "whi", "wid", "wif", "win", "wir",
    "wit", "wma", "wom", "wor", "wou", "wpf", "wri", "wsc", "wsh", "wss", "wtf", "www", "xar", "xcb", "xdg", "xen",
    "xfs", "xid", "xma", "xor", "xrd", "xss", "xxd", "xyz", "yah", "yam", "yaz", "yea", "yor", "yrn", "ytd", "zed",
    "zen", "zer", "zfs", "zig", "zsh", "zst",
    // 高頻安全開發／CLI 詞彙（嚴守長度 ≥ 3、大千違規 ≥ 2、且不被現有前綴遮蔽）。
    "auth", "bash", "beta", "brew", "cert", "demo", "docs", "eval", "host", "http", "impl", "json", "mock", "null",
    "nvim", "pull", "rust", "spec", "sudo", "uuid", "void", "yarn",
    // 使用者指定（含大千排列下違規 < 2 次、但實務上避開常見中文輸入順序之技術詞彙與字根）。
    "vpn", "zoo", "cal", "tea", "fa", "asp", "oll", "nvm", "cur", "cms", "cd4", "kil", "cla", "ope", "bui",
  ]

  /// 供熱路徑 O(1) 查詢的內建單字集合。
  static let all: Set<String> = Set(allEntries)

  /// 內建單字最短長度（供熱路徑 O(1) 早退）。
  static let minLength: Int = allEntries.map(\.count).min() ?? 0

  /// 內建單字最長長度（供熱路徑 O(1) 早退）。
  static let maxLength: Int = allEntries.map(\.count).max() ?? 0

  /// 解析使用者自訂自動轉英詞彙字串：以逗號（半／全形）、空白或換行分隔，
  /// 僅收錄長度 ≥ 2 且全為 ASCII 英數字元的詞彙（自動轉小寫）。
  static func parseCustomWords(_ raw: String) -> Set<String> {
    guard !raw.isEmpty else { return [] }
    var result: Set<String> = []
    var tokenScalars: [Unicode.Scalar] = []
    tokenScalars.reserveCapacity(16)
    var tokenIsValidASCIIAlnum = true

    func flushToken() {
      defer {
        tokenScalars.removeAll(keepingCapacity: true)
        tokenIsValidASCIIAlnum = true
      }
      guard tokenIsValidASCIIAlnum, tokenScalars.count >= 2 else { return }
      var lowered = ""
      lowered.unicodeScalars.reserveCapacity(tokenScalars.count)
      for scalar in tokenScalars {
        if scalar.value >= 0x41, scalar.value <= 0x5A,
           let lower = Unicode.Scalar(scalar.value + 32) {
          lowered.unicodeScalars.append(lower)
        } else {
          lowered.unicodeScalars.append(scalar)
        }
      }
      result.insert(lowered)
    }

    for scalar in raw.unicodeScalars {
      let value = scalar.value
      // 分隔符：ASCII 逗號、全形逗號、空白／換行／定位／全形空白字元。
      if value == 0x2C || value == 0xFF0C || value == 0x20 || value == 0x09
        || value == 0x0A || value == 0x0D || value == 0x3000 {
        flushToken()
        continue
      }
      guard tokenIsValidASCIIAlnum else { continue }
      let isDigit = (value >= 0x30 && value <= 0x39)
      let isUpper = (value >= 0x41 && value <= 0x5A)
      let isLower = (value >= 0x61 && value <= 0x7A)
      if isDigit || isUpper || isLower {
        tokenScalars.append(scalar)
      } else {
        tokenIsValidASCIIAlnum = false
      }
    }
    flushToken()
    return result
  }
}
