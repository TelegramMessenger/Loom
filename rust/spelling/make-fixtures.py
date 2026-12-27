import argparse
from pathlib import Path

ONSETS = (
    "b", "br", "d", "dr", "f", "fl", "g", "gr",
    "k", "kl", "kr", "l", "m", "n", "p", "pl",
    "pr", "r", "s", "sk", "sl", "sp", "st", "t",
    "tr", "v", "vr", "z",
)
VOWELS = ("a", "e", "i", "o", "u", "ai", "au", "ea", "ei", "oa", "ou", "ie")
CODAS = (
    "", "b", "d", "f", "g", "k", "l", "ld",
    "lm", "m", "n", "nd", "nk", "nt", "p", "r",
    "rd", "rk", "rm", "rn", "rt", "s", "sk", "t",
)
ALPHABET = "abcdefghijklmnopqrstuvwxyz"

BROKEN_UTF16_QUERIES = (
    "",
    "=u16:d800",
    "=u16:dc00",
    "=u16:dfff",
    "=u16:dc00 d800",
    "=u16:0062 0072 d800 0061 006d",
    "=u16:d800 d801 dc00",
    "=u16:d801 dc00 0061",
    "\U00010400\U00010428a",
    "\U00010400\U00010428b",
)

LONG_QUERIES = (
    "b" * 64,
    "b" * 65,
    "k" * 128,
    "k" * 129,
    "m" * 200,
)


class Rng:
    def __init__(self, seed: int) -> None:
        self.state = seed & 0xFFFFFFFFFFFFFFFF

    def next(self) -> int:
        x = self.state
        x ^= (x << 13) & 0xFFFFFFFFFFFFFFFF
        x ^= x >> 7
        x ^= (x << 17) & 0xFFFFFFFFFFFFFFFF
        self.state = x
        return x

    def below(self, limit: int) -> int:
        return self.next() % limit

    def pick(self, items):
        return items[self.below(len(items))]


def write_bytes(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def write_case(out: Path, name: str, aff: bytes, dic: bytes, words: list[str]) -> None:
    write_bytes(out / f"{name}.aff", aff)
    write_bytes(out / f"{name}.dic", dic)
    body = "".join(f"{word}\n" for word in words).encode("utf-8")
    write_bytes(out / f"{name}.words", body)


def common_edges(extra: list[str]) -> list[str]:
    return extra + list(LONG_QUERIES) + list(BROKEN_UTF16_QUERIES)


def make_plain(out: Path) -> None:
    aff = (
        b"\xef\xbb\xbfSET UTF-8\n"
        b"TRY esianrtolcdugmphbyfvkwz'\n"
        b"KEY qwertyuiop|asdfghjkl|zxcvbnm\n"
        b"KEEPCASE K\n"
        b"FORBIDDENWORD F\n"
        b"NOSUGGEST !\n"
        b"WARN W\n"
        b"FORBIDWARN\n"
    )
    dic = (
        "\ufeff26\n"
        "bram\n"
        "kelor\n"
        "tavin\n"
        "zomir\n"
        "plena\n"
        "duskra\n"
        "morbik\n"
        "vren\n"
        "seltor\n"
        "kardum\n"
        "nivol\n"
        "fasken\n"
        "Zorvak\n"
        "KLRX\n"
        "VrenKlor\n"
        "mPa/K\n"
        "skarn/!\n"
        "drak/F\n"
        "quol/W\n"
        "nel\\/tor\n"
        "brem po:noun ph:bremm\n"
        "truv\n"
        "plon\n"
        "truv plon\n"
        "\U00010400\U00010428a\n"
        "bram\U00010400\n"
    ).encode("utf-8")
    words = common_edges([
        "bram", "Bram", "BRAM", "bRAM", "kelor", "Kelor", "KELOR",
        "Zorvak", "ZORVAK", "zorvak", "KLRX", "klrx", "Klrx",
        "VrenKlor", "VRENKLOR", "vrenklor", "Vrenklor",
        "mPa", "MPA", "Mpa", "mpa",
        "skarn", "skarm", "drak", "Drak", "DRAK", "drakk",
        "quol", "nel/tor", "brem", "bremm",
        "bram.", "kelor...", "42", "3.14", "1,000", "2-3", "3..14",
        "bram-kelor", "-bram", "bram-", "bram-kelro",
        "barm", "bramm", "bra", "brxam", "kelo", "kelro", "kelorx",
        "taivn", "tvain", "tavxn", "zomri", "zomxx", "zoxir",
        "plen", "plenxa", "duska", "duskraa", "duskrx", "morbk", "morbix",
        "truvplon", "kardun", "kradum", "nivlo", "faksen", "sletor",
        "bram\U00010400", "barm\U00010400", "bram\U00010428",
    ])
    write_case(out, "plain", aff, dic, words)


def make_affixes(out: Path) -> None:
    aff = (
        b"\xef\xbb\xbfSET UTF-8\n"
        b"# synthetic affix table\n"
        b"TRY esianrtolcdugmphbyfvkwz'\n"
        b"FULLSTRIP\n"
        b"NEEDAFFIX N\n"
        b"CIRCUMFIX X\n"
        b"KEEPCASE K\n"
        b"FORBIDDENWORD F\n"
        b"NOSUGGEST !\n"
        b"SUBSTANDARD Z\n"
        b"IGNORE ()\n"
        b"\n"
        b"PFX U Y 2\n"
        b"PFX U 0 pre . # prefix\n"
        b"PFX U 0 re [aeiou]\n"
        b"\n"
        b"PFX G Y 1\n"
        b"PFX G 0 ge/X .\n"
        b"\n"
        b"SFX S Y 4\n"
        b"SFX S y ies [^aeiou]y\n"
        b"SFX S 0 s [aeiou]y\n"
        b"SFX S 0 es [sxzh]\n"
        b"SFX S 0 s [^sxzhy]\n"
        b"\n"
        b"SFX D Y 3\n"
        b"SFX D 0 d e\n"
        b"SFX D y ied [^aeiou]y\n"
        b"SFX D 0 ed/S [^ey]\n"
        b"\n"
        b"SFX M N 1\n"
        b"SFX M 0 'm .\n"
        b"\n"
        b"SFX C Y 2\n"
        b"SFX C 0 en/X .\n"
        b"SFX C 0 et .\n"
        b"\n"
        b"SFX Q Y 1\n"
        b"SFX Q br full .\n"
    )
    dic = (
        b"14\n"
        b"bram/USDM\n"
        b"kelry/SD\n"
        b"tavay/SD\n"
        b"zomix/SD\n"
        b"plene/USD\n"
        b"alor/US\n"
        b"vren/NC\n"
        b"dusk/GC\n"
        b"br/Q\n"
        b"klor/K\n"
        b"prebram/F\n"
        b"nivol/!\n"
        b"fask/Z\n"
        b"mor(b)ik/S\n"
    )
    words = common_edges([
        "bram", "brams", "bramed", "brameds", "bram'm",
        "prebram", "prebrams", "prebramed", "prebram'm",
        "kelry", "kelries", "kelried", "kelrys", "kelryed",
        "tavay", "tavays", "tavayed", "tavaies",
        "zomix", "zomixes", "zomixs", "zomixed", "zomixeds",
        "plene", "plenes", "plened", "preplene", "preplened",
        "alor", "realor", "realors", "prealor", "rebram",
        "vren", "vrenet", "vrenen",
        "dusk", "dusket", "dusken", "gedusk", "gedusken", "gedusket",
        "br", "full",
        "klor", "Klor", "KLOR",
        "nivol", "nivlo", "fask", "fasx",
        "morbik", "mor(b)ik", "morbiks", "mor(b)iks",
        "brmas", "kelreis", "zomixe", "geduskn", "preplen", "reloar",
    ])
    write_case(out, "affixes", aff, dic, words)


def make_long_flags(out: Path) -> None:
    aff = (
        b"SET UTF-8\n"
        b"FLAG long\n"
        b"TRY esianrtolcdugmphbyfvkwz\n"
        b"NOSPLITSUGS\n"
        b"FORBIDDENWORD Ff\n"
        b"NOSUGGEST Ns\n"
        b"AF 3\n"
        b"AF AaBb\n"
        b"AF Cc\n"
        b"AF AaNs\n"
        b"\n"
        b"PFX Pp Y 1\n"
        b"PFX Pp 0 pro .\n"
        b"\n"
        b"SFX Aa Y 2\n"
        b"SFX Aa 0 or/2 [bcdfghjklmnpqrstvwxz]\n"
        b"SFX Aa a er/2 a\n"
        b"\n"
        b"SFX Bb Y 1\n"
        b"SFX Bb 0 ing .\n"
        b"\n"
        b"SFX Cc Y 1\n"
        b"SFX Cc 0 s .\n"
    )
    dic = (
        b"8\n"
        b"bram/1\n"
        b"plena/1\n"
        b"kelor/PpCc\n"
        b"tavin/3\n"
        b"zomir/Ff\n"
        b"vren/AaPp\n"
        b"dusk\n"
        b"morb\n"
    )
    words = common_edges([
        "bram", "bramor", "bramors", "braming", "brams", "bramings",
        "plena", "plener", "pleners", "plenaing", "plenaor",
        "kelor", "prokelor", "kelors", "prokelors",
        "tavin", "tavinor", "tavinors", "tavn", "tavinr",
        "zomir", "Zomir", "zomri",
        "vren", "provren", "vrenor", "provrenor", "provrenors",
        "duskmorb", "bramro", "plenre", "prokelro", "vrenro",
    ])
    write_case(out, "long_flags", aff, dic, words)


def make_num_flags(out: Path) -> None:
    aff = (
        b"SET UTF-8\n"
        b"FLAG num\n"
        b"TRY esianrtolcdugmphbyfvkwz0123456789\n"
        b"COMPOUNDMIN 1\n"
        b"ONLYINCOMPOUND 500\n"
        b"FORBIDDENWORD 65500\n"
        b"AF 2\n"
        b"AF 0,100,200\n"
        b"AF 300,500\n"
        b"\n"
        b"PFX 0 Y 1\n"
        b"PFX 0 0 sub .\n"
        b"\n"
        b"SFX 100 Y 1\n"
        b"SFX 100 0 al/200 .\n"
        b"\n"
        b"SFX 200 Y 1\n"
        b"SFX 200 0 is .\n"
        b"\n"
        b"COMPOUNDRULE 2\n"
        b"COMPOUNDRULE (10)*(11)(300)\n"
        b"COMPOUNDRULE (10)*(12)(301)\n"
    )
    dic = (
        b"10\n"
        b"bram/1\n"
        b"kelor/0,200\n"
        b"zomir/65500\n"
        b"plena/70000\n"
        b"0/10,12\n"
        b"1/10,11\n"
        b"2/10,12\n"
        b"1st/2\n"
        b"2nd/301,500\n"
        b"tavin/100\n"
    )
    words = common_edges([
        "bram", "subbram", "bramal", "bramalis", "bramis", "subbramalis",
        "kelor", "subkelor", "keloris", "subkeloris", "keloral",
        "zomir", "Zomir", "plena", "tavin", "tavinal", "tavinalis",
        "11st", "2011st", "22nd", "102nd", "12nd", "21st", "1st", "2nd",
        "subbrma", "bramalsi", "kelro", "tavn",
    ])
    write_case(out, "num_flags", aff, dic, words)


def make_compounds(out: Path) -> None:
    aff = (
        b"SET UTF-8\n"
        b"TRY esianrtolcdugmphbyfvkwz-\n"
        b"COMPOUNDMIN 3\n"
        b"COMPOUNDFLAG c\n"
        b"COMPOUNDBEGIN b\n"
        b"COMPOUNDMIDDLE m\n"
        b"COMPOUNDEND e\n"
        b"ONLYINCOMPOUND o\n"
        b"COMPOUNDPERMITFLAG p\n"
        b"COMPOUNDFORBIDFLAG x\n"
        b"FORCEUCASE U\n"
        b"CHECKCOMPOUNDDUP\n"
        b"CHECKCOMPOUNDCASE\n"
        b"CHECKCOMPOUNDTRIPLE\n"
        b"SIMPLIFIEDTRIPLE\n"
        b"CHECKCOMPOUNDREP\n"
        b"COMPOUNDMORESUFFIXES\n"
        b"BREAK 3\n"
        b"BREAK -\n"
        b"BREAK ^-\n"
        b"BREAK -$\n"
        b"REP 2\n"
        b"REP d t\n"
        b"REP ^pre pro\n"
        b"CHECKCOMPOUNDPATTERN 2\n"
        b"CHECKCOMPOUNDPATTERN rk kl\n"
        b"CHECKCOMPOUNDPATTERN 0/b vr\n"
        b"COMPOUNDRULE 1\n"
        b"COMPOUNDRULE q*w?r\n"
        b"\n"
        b"SFX S Y 1\n"
        b"SFX S 0 s/pbmo .\n"
        b"SFX A Y 1\n"
        b"SFX A 0 er/Bcp .\n"
        b"SFX B Y 1\n"
        b"SFX B 0 s/cp .\n"
    )
    dic = (
        b"19\n"
        b"bram/S\n"
        b"kelor/bme\n"
        b"tavin/be\n"
        b"zomir/o\n"
        b"plenn/c\n"
        b"nark/c\n"
        b"klor/c\n"
        b"Dusk/c\n"
        b"vren/e\n"
        b"morb/Ac\n"
        b"selt/c\n"
        b"fask/cU\n"
        b"pre/c\n"
        b"prokelor\n"
        b"kard/c\n"
        b"kartkelor\n"
        b"xa/q\n"
        b"ye/w\n"
        b"zo/r\n"
    )
    words = common_edges([
        "bram", "kelor", "bramskelor", "bramstavin", "kelortavin", "bramskelortavin",
        "brams", "bramkelor", "zomir", "kelorkelror", "kelorkelor", "tavinZomir",
        "plennark", "plennnark", "narkklor", "klorplenn",
        "Dusklor", "Dusknark", "narkDusk", "Duskselt",
        "bramsvren", "kelorvren",
        "morb", "morber", "morbers", "morbselt", "morberselt", "morbersselt", "seltmorbers",
        "seltfask", "Seltfask", "SELTFASK",
        "prekelor", "kardkelor",
        "-kelor", "kelor-", "kelor-tavin",
        "xazo", "xayez", "xayezo", "xaxazo", "xaxayezo", "yezo",
        "bramskelro", "kelrotavin", "plennrak", "seltfaks", "morbre",
    ])
    write_case(out, "compounds", aff, dic, words)


def make_compounds_hu(out: Path) -> None:
    aff = (
        "SET UTF-8\n"
        "LANG hu_HU\n"
        "TRY aáeéiíoóöőuúüűbcdfghjklmnpqrstvwxyz\n"
        "COMPOUNDFLAG Y\n"
        "BREAK 2\n"
        "BREAK -\n"
        "BREAK \u2013\n"
        "COMPOUNDFORBIDFLAG %\n"
        "COMPOUNDPERMITFLAG @\n"
        "COMPOUNDWORDMAX 2\n"
        "COMPOUNDROOT y\n"
        "COMPOUNDSYLLABLE 6 aáeéiíoóöőuúüű\n"
        "PFX X Y 2\n"
        "PFX X 0 be .\n"
        "PFX X 0 ösz .\n"
        "SFX K Y 3\n"
        "SFX K 0 ok/%@T t\n"
        "SFX K 0 zik/T .\n"
        "SFX K 0 i t\n"
        "SFX T Y 1\n"
        "SFX T 0 at .\n"
    ).encode("utf-8")
    dic = (
        "10\n"
        "bérk/F\n"
        "dölm/G\n"
        "kelot/YXK\n"
        "tavon/YyK\n"
        "zorim/Y%\n"
        "plén/Y\n"
        "kard/Y\n"
        "plénkard\n"
        "vren-\n"
        "selt/Y\n"
    ).encode("utf-8")
    words = common_edges([
        "bekelot", "öszkelot", "bekelottavon", "bekelottavonok", "bekelottavoni",
        "bekelotplén", "öszkelotplén", "plénkard", "kardselt", "plénkardselt",
        "bérkkelot-zorim", "Dölmkelot-zorim", "BÉRKKELOT-PLÉN", "bérkkelot",
        "vren-zorim", "plén-vren-kelot", "zorim-vren", "bérkkelot\u2013plén",
        "plénkelotok", "plénkelotzik", "plénkelotzikat", "plénkelotokat",
        "bekelottavno", "plénkrad", "bérkkelo-zorim",
    ])
    write_case(out, "compounds_hu", aff, dic, words)


def make_replacements(out: Path) -> None:
    aff = (
        "SET UTF-8\n"
        "TRY esianrtolcdugmphbyfvkwzßäöü'\n"
        "KEY qwertyuiop|asdfghjkl|zxcvbnm\n"
        "CHECKSHARPS\n"
        "KEEPCASE K\n"
        "COMPOUNDFLAG c\n"
        "MAXNGRAMSUGS 6\n"
        "ICONV 3\n"
        "ICONV \u2019 '\n"
        "ICONV _ae_ ä\n"
        "ICONV ~ 0\n"
        "OCONV 1\n"
        "OCONV ' \u2019\n"
        "REP 6\n"
        "REP f ph\n"
        "REP ^klo$ klo_ren\n"
        "REP shun$ tion\n"
        "REP ^vr fr\n"
        "REP zz ss\n"
        "REP x ks\n"
        "MAP 3\n"
        "MAP aáä(ae)\n"
        "MAP oóö(oe)\n"
        "MAP sß(ss)\n"
    ).encode("utf-8")
    dic = (
        "15\n"
        "phram\n"
        "klo\n"
        "ren\n"
        "kelotion\n"
        "frenik\n"
        "zomüß/c\n"
        "braß/K\n"
        "tavin/c\n"
        "morbä\n"
        "dusk's\n"
        "plénö\n"
        "vrenks\n"
        "seltor ph:zelt->selt\n"
        "kardum ph:kard*\n"
        "nivol ph:nyvol\n"
    ).encode("utf-8")
    words = common_edges([
        "phram", "fram", "klo", "kloren", "keloshun", "kelotion",
        "vrenik", "frenik", "vrenx", "vrenks",
        "zomüß", "Zomüß", "ZOMÜSS", "zomüss", "ZOMÜß",
        "braß", "Braß", "BRASS", "brass", "BRAß",
        "zomüßtavin", "ZOMÜSSTAVIN", "zomüsstavin",
        "morbä", "morb~ä", "ae", "dusk's", "dusk\u2019s", "duskz",
        "pleno", "plaeon", "plénö", "zeltor", "kardu", "nyvol",
        "phrma", "klotino", "frenki", "mroba", "selto", "kadrum",
    ])
    write_case(out, "replacements", aff, dic, words)


def make_turkish(out: Path) -> None:
    aff = (
        "SET UTF-8\n"
        "LANG tr_TR\n"
        "TRY aeiıoöuübcçdfgğhjklmnprsştvyz\n"
        "KEY qwertyuıopğü|asdfghjklşi|zxcvbnmöç\n"
        "MAP 5\n"
        "MAP iİıI\n"
        "MAP oöOÖ\n"
        "MAP uüUÜ\n"
        "MAP cçCÇ\n"
        "MAP sşSŞ\n"
        "SFX A Y 2\n"
        "SFX A 0 lar [aıou]\n"
        "SFX A 0 ler [eiöü]\n"
        "SFX B Y 2\n"
        "SFX B 0 ın [aı]\n"
        "SFX B 0 in [ei]\n"
    ).encode("utf-8")
    dic = (
        "10\n"
        "ıstak/AB\n"
        "izmol/A\n"
        "kıven/AB\n"
        "tilor/A\n"
        "şibek/A\n"
        "çirak/A\n"
        "öbül/A\n"
        "üver/A\n"
        "İzkar/A\n"
        "Irmol/A\n"
    ).encode("utf-8")
    words = common_edges([
        "ıstak", "Istak", "ISTAK", "İstak", "İSTAK", "ıstaklar", "ISTAKLAR",
        "izmol", "İzmol", "İZMOL", "Izmol", "IZMOL", "izmoller", "İZMOL",
        "kıven", "Kıven", "KIVEN", "KİVEN", "kıvenin", "kıvenın",
        "tilor", "Tilor", "TİLOR", "TILOR", "şibek", "ŞİBEK", "çirak", "ÇİRAK",
        "öbül", "ÖBÜL", "üver", "ÜVER",
        "İzkar", "İZKAR", "izkar", "Izkar", "IZKAR",
        "Irmol", "IRMOL", "ırmol", "İrmol", "İRMOL",
        "ıstka", "izmlo", "kıvne", "sibek", "cirak", "obul", "uver", "ızmol", "istak",
    ])
    write_case(out, "turkish", aff, dic, words)


def make_8bit(out: Path) -> None:
    latin_aff = (
        "SET ISO8859-1\n"
        "TRY esianrtolcdugmphbyfvkwzéàôüçß\n"
        "REP 2\n"
        "REP e é\n"
        "REP o ô\n"
        "PFX P Y 1\n"
        "PFX P 0 pré .\n"
        "SFX S Y 2\n"
        "SFX S 0 s [éàôü]\n"
        "SFX S 0 es [^éàôü]\n"
    ).encode("latin-1")
    latin_dic = (
        "7\n"
        "bramé/PS\n"
        "kelôr/S\n"
        "tavïn/P\n"
        "plénà/S\n"
        "vrenç/S\n"
        "Élor/S\n"
        "zomü/S\n"
    ).encode("latin-1")
    latin_words = common_edges([
        "bramé", "bramés", "prébramé", "prébramés", "Bramé", "BRAMÉ",
        "kelôr", "kelôres", "Kelôr", "KELÔR",
        "tavïn", "prétavïn", "plénà", "plénàs", "vrenç", "vrençes",
        "Élor", "Élores", "élor", "zomü", "zomüs",
        "brame", "kelor", "tavin", "plena", "vrenc", "zomu", "prebrame",
    ])
    write_case(out, "latin1", latin_aff, latin_dic, latin_words)

    koi_aff = (
        "SET KOI8-R\n"
        "TRY оаитенрсвйлпкьыяудмзшбчгщюжцёхфэъ\n"
        "SFX A Y 3\n"
        "SFX A а ы а\n"
        "SFX A а е а\n"
        "SFX A а ой а\n"
        "SFX B Y 2\n"
        "SFX B 0 ов [кнр]\n"
        "SFX B 0 ам [кнр]\n"
    ).encode("koi8-r")
    koi_dic = (
        "7\n"
        "келора/A\n"
        "тавина/A\n"
        "брамок/B\n"
        "зомир/B\n"
        "Плена/A\n"
        "нивела/A\n"
        "вордек/B\n"
    ).encode("koi8-r")
    koi_words = common_edges([
        "келора", "келоры", "келоре", "келорой", "Келора", "КЕЛОРЫ",
        "тавина", "тавины", "брамок", "брамоков", "брамокам",
        "зомир", "зомиров", "Плена", "Плены", "ПЛЕНЫ", "плена",
        "нивела", "вордек", "вордекам",
        "келорв", "тавниа", "брамко", "зомиор", "нивла", "вордке",
    ])
    write_case(out, "koi8r", koi_aff, koi_dic, koi_words)

    cp_aff = (
        "SET MICROSOFT-CP1251\n"
        "TRY оаитенрсвйлпкьыяудмзшбчгщюжцёхфэъ\n"
        "SFX A Y 2\n"
        "SFX A а у а\n"
        "SFX A а ы а\n"
    ).encode("cp1251")
    cp_dic = (
        b"5\n"
        + "драста/A\nмоблик\nсалкума/A\n".encode("cp1251")
        + b"bad\x98word\n"
        + "нивор\n".encode("cp1251")
    )
    cp_words = common_edges([
        "драста", "драсту", "драсты", "Драста", "ДРАСТА",
        "моблик", "салкума", "салкуму", "нивор",
        "bad\ufffdword", "драса", "моблки", "салкум", "нивop",
    ])
    write_case(out, "cp1251", cp_aff, cp_dic, cp_words)


def make_broken(out: Path) -> None:
    write_case(
        out,
        "broken_bad_set",
        b"SET ISCII-DEVANAGARI\n",
        b"1\nbram\n",
        common_edges(["bram", "barm"]),
    )

    write_case(
        out,
        "broken_empty",
        b"",
        b"",
        common_edges(["bram", "42", "-"]),
    )

    broken_aff = (
        b"SET UTF-8\n"
        b"AF 1\n"
        b"AF 1\n"
        b"PFX\n"
        b"SFX A Y 9999\n"
        b"SFX A 0\n"
        b"SFX A 0 /\n"
        b"SFX A 0 a/9 [\n"
        b"SFX A 0 s .\n"
        b"REP\n"
        b"REP 2\n"
        b"REP ^$ x\n"
        b"REP a b\n"
        b"MAP 1\n"
        b"MAP (((\n"
        b"COMPOUNDRULE 1\n"
        b"COMPOUNDRULE (((\n"
        b"BREAK 1\n"
        b"BREAK ^\n"
        b"ICONV 1\n"
        b"ICONV _ _\n"
        b"CHECKCOMPOUNDPATTERN 1\n"
        b"CHECKCOMPOUNDPATTERN / /\n"
        b"TRY ab\xff\xc0\xaf\n"
    )
    broken_dic = (
        b"99999999999999999999\n"
        b"/\n"
        b"//\n"
        b"ab/A/B\n"
        b"\\/\n"
        b"ab ph:\n"
        b"ab ph:->\n"
        b"ab ph:x*\n"
        b"raw\xff\n"
        b"over\xc0\xaf\n"
        b"surr\xed\xa0\x80\n"
        b"cut\xf0\x90\n"
    )
    broken_words = common_edges([
        "ab", "abs", "aba", "/", "-", "a-b-", "..", "AB",
        "raw\ufffd", "over\ufffd\ufffd", "surr\ufffd\ufffd\ufffd", "cut\ufffd\ufffd",
        "ax", "ba",
    ])
    write_case(out, "broken_syntax", broken_aff, broken_dic, broken_words)

    tired_sfx_a = [f"SFX A 0 k/AB [k{i}]" for i in range(120)]
    tired_sfx_b = [f"SFX B 0 k/BA [k{i}]" for i in range(120)]
    tired_reps = [f"REP k {i}k" for i in range(80)]
    tired_aff = (
        "SET UTF-8\n"
        "TRY kmz\n"
        "COMPOUNDMIN 1\n"
        "COMPOUNDFLAG c\n"
        "CHECKCOMPOUNDREP\n"
        f"REP {len(tired_reps)}\n"
        + "\n".join(tired_reps)
        + "\n"
        "COMPOUNDRULE 2\n"
        "COMPOUNDRULE k*m*k*m*k*m*z\n"
        "COMPOUNDRULE m*k*m*k*z\n"
        f"SFX A Y {len(tired_sfx_a)}\n"
        + "\n".join(tired_sfx_a)
        + "\n"
        f"SFX B Y {len(tired_sfx_b)}\n"
        + "\n".join(tired_sfx_b)
        + "\n"
    ).encode("utf-8")
    tired_dic = (
        b"7\n"
        b"k/cABkm\n"
        b"kk/cABkm\n"
        b"kkk/ckm\n"
        b"kkkk/ckm\n"
        b"kkkkk/ckm\n"
        b"kkm/Bc\n"
        b"z/z\n"
    )
    tired_words = common_edges([
        "k", "kk", "kkm", "k" * 60 + "m", "k" * 40 + "q",
        "-" * 60 + "m", "km" * 30 + "q", "kkz", "kmz",
    ])
    write_case(out, "tired", tired_aff, tired_dic, tired_words)


def heavy_flag(prefix: str, index: int) -> str:
    digits = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    return prefix + digits[index]


def make_heavy(out: Path) -> None:
    rng = Rng(0x5EED_CAFE_1234_5678)

    pfx_flags = [heavy_flag("P", i) for i in range(10)]
    sfx_flags = [heavy_flag(ch, i) for ch in ("S", "T", "U") for i in range(30)]
    cont_flags = sfx_flags[:10]
    compound_flag = "Cp"
    forbidden_flag = "Ff"
    nosuggest_flag = "Ns"
    keepcase_flag = "Kc"

    pfx_adds = (
        "pre", "pro", "sub", "re", "un", "de", "in", "ex", "co", "di",
        "bi", "tri", "con", "dis", "mis", "non", "out", "per", "sur", "tra",
        "al", "ar", "en", "em", "im", "ir", "ob", "op", "ad", "ap",
    )
    pfx_conds = (
        ".", "[aeiou]", "[^aeiou]", "[bdgkpt]", "[flmnrs]",
        "[bcdf]", "[ghklm]", "[nprst]", "[tvwz]", "[^bdg]",
    )
    sfx_adds = (
        "s", "es", "ed", "er", "en", "al", "ar", "an", "at", "el",
        "em", "et", "ic", "id", "il", "in", "is", "it", "ol", "on",
        "or", "os", "ot", "ul", "um", "un", "ur", "us", "ing", "ion",
        "ist", "ism", "ity", "ive", "ous", "ant", "ent", "ary", "ory", "ate",
        "ize", "ify", "ful", "dom", "age", "ure", "ade", "ine", "ite", "ose",
    )
    sfx_conds = (
        ".", "[aeiou]", "[^aeiou]", "[bdg]", "[kpt]",
        "[lmnr]", "[sz]", "[fksv]", "[^sxz]", "[aeo]",
    )

    aff_lines = [
        "SET UTF-8",
        "FLAG long",
        "TRY esianrtolcdugmphbyfvkwz",
        "KEY qwertyuiop|asdfghjkl|zxcvbnm",
        f"COMPOUNDFLAG {compound_flag}",
        "COMPOUNDMIN 4",
        f"FORBIDDENWORD {forbidden_flag}",
        f"NOSUGGEST {nosuggest_flag}",
        f"KEEPCASE {keepcase_flag}",
        "MAXNGRAMSUGS 4",
    ]

    rep_pairs = [
        ("f", "ph"), ("ph", "f"), ("k", "c"), ("c", "k"), ("z", "s"),
        ("s", "z"), ("ie", "ei"), ("ei", "ie"), ("ai", "ae"), ("ae", "ai"),
        ("ou", "au"), ("au", "ou"), ("ea", "ee"), ("oa", "oo"), ("t", "d"),
        ("d", "t"), ("p", "b"), ("b", "p"), ("g", "k"), ("v", "f"),
        ("shun$", "tion"), ("^vr", "fr"), ("^kl", "cl"), ("^kr", "cr"),
        ("nd", "nt"), ("nt", "nd"), ("rd", "rt"), ("rk", "rc"), ("lm", "ln"),
        ("rn", "rm"),
    ]
    aff_lines.append(f"REP {len(rep_pairs)}")
    for src, dst in rep_pairs:
        aff_lines.append(f"REP {src} {dst}")

    aff_lines.extend([
        "MAP 4",
        "MAP aáä",
        "MAP eéë",
        "MAP oóö",
        "MAP uúü",
    ])

    pfx_rules: dict[str, list[tuple[str, str]]] = {}
    for p_idx, flag in enumerate(pfx_flags):
        cross = "Y" if p_idx % 5 != 4 else "N"
        count = 50
        aff_lines.append(f"PFX {flag} {cross} {count}")
        rules = []
        for r in range(count):
            add = pfx_adds[(p_idx * 7 + r) % len(pfx_adds)]
            if r >= len(pfx_adds):
                add = add + ALPHABET[(p_idx + r) % 5]
            cond = pfx_conds[(p_idx + r) % len(pfx_conds)]
            aff_lines.append(f"PFX {flag} 0 {add} {cond}")
            rules.append((add, cond))
        pfx_rules[flag] = rules

    sfx_rules: dict[str, list[tuple[str, str, str]]] = {}
    for s_idx, flag in enumerate(sfx_flags):
        cross = "Y" if s_idx % 6 != 5 else "N"
        count = 50
        aff_lines.append(f"SFX {flag} {cross} {count}")
        rules = []
        for r in range(count):
            add = sfx_adds[(s_idx * 11 + r) % len(sfx_adds)]
            cond = sfx_conds[(s_idx + r) % len(sfx_conds)]
            strip = "0"
            if r % 9 == 0:
                strip = "e"
                cond = "e"
            elif r % 9 == 1:
                strip = "a"
                cond = "a"
            cont = ""
            if s_idx >= 10 and r % 7 == 0:
                cont = "/" + cont_flags[(s_idx + r) % len(cont_flags)]
            aff_lines.append(f"SFX {flag} {strip} {add}{cont} {cond}")
            rules.append((strip, add, cond))
        sfx_rules[flag] = rules

    word_count = 300_000
    stems: list[str] = []
    stem_flags: list[str] = []
    seen: set[str] = set()

    while len(stems) < word_count:
        o1 = rng.pick(ONSETS)
        v1 = rng.pick(VOWELS)
        c1 = rng.pick(CODAS)
        o2 = rng.pick(ONSETS)
        v2 = rng.pick(VOWELS)
        c2 = rng.pick(CODAS)
        word = o1 + v1 + c1 + o2 + v2 + c2
        if len(word) > 14 or rng.below(10) == 0:
            word = o1 + v1 + o2 + v2 + c2
        if word in seen:
            continue
        seen.add(word)
        idx = len(stems)
        flags = ""
        roll = idx % 20
        if roll < 12:
            flags += sfx_flags[rng.below(len(sfx_flags))]
        if roll < 5:
            flags += pfx_flags[rng.below(len(pfx_flags))]
        if roll in (2, 7):
            flags += sfx_flags[rng.below(len(sfx_flags))]
        if roll == 13:
            flags += compound_flag
        elif roll == 14:
            word = word.capitalize()
        elif roll == 15 and len(word) <= 7:
            word = word.upper()
            flags += keepcase_flag
        elif roll == 16:
            flags += nosuggest_flag
        elif roll == 17:
            flags += forbidden_flag
        stems.append(word)
        stem_flags.append(flags)

    dic_lines = [str(word_count)]
    for stem, flags in zip(stems, stem_flags):
        dic_lines.append(f"{stem}/{flags}" if flags else stem)

    def mutate_one(word: str) -> str:
        if len(word) < 3:
            return word + "x"
        kind = rng.below(4)
        pos = 1 + rng.below(len(word) - 2)
        if kind == 0:
            if word[pos] != word[pos + 1]:
                return word[:pos] + word[pos + 1] + word[pos] + word[pos + 2:]
            return word[:pos] + word[pos + 1:]
        if kind == 1:
            return word[:pos] + word[pos + 1:]
        if kind == 2:
            ch = ALPHABET[(ord(word[pos]) - 97 + 1 + rng.below(25)) % 26]
            return word[:pos] + ch + word[pos:]
        ch = ALPHABET[(ord(word[pos]) - 97 + 1 + rng.below(25)) % 26]
        return word[:pos] + ch + word[pos + 1:]

    def mutate_two(word: str) -> str:
        return mutate_one(mutate_one(word))

    accepts_words: list[str] = []
    compound_stems = [s for s, f in zip(stems, stem_flags) if compound_flag in f]
    for i in range(200_000):
        slot = i % 20
        idx = rng.below(word_count)
        base = stems[idx]
        flags = stem_flags[idx]
        if slot < 9:
            accepts_words.append(base)
        elif slot < 11:
            accepts_words.append(base.capitalize())
        elif slot == 11:
            accepts_words.append(base.upper())
        elif slot < 15:
            applied = base
            if flags and flags[0] in ("S", "T", "U"):
                f = flags[:2]
                for strip, add, cond in sfx_rules[f]:
                    if cond == "." and strip == "0":
                        applied = base + add
                        break
            if slot == 14 and len(flags) >= 4 and flags[2] == "P":
                pf = flags[2:4]
                for add, cond in pfx_rules[pf]:
                    if cond == ".":
                        applied = add + applied
                        break
            accepts_words.append(applied)
        elif slot == 15:
            first = compound_stems[rng.below(len(compound_stems))]
            second = compound_stems[rng.below(len(compound_stems))]
            accepts_words.append(first + second)
        elif slot == 16:
            accepts_words.append(f"{base}-{stems[rng.below(word_count)]}")
        elif slot < 19:
            accepts_words.append(mutate_one(base.lower()))
        else:
            accepts_words.append(mutate_two(base.lower()))

    suggest_words: list[str] = []
    suggest_seen: set[str] = set()
    lower_stems = {s.lower() for s in stems}
    while len(suggest_words) < 200:
        idx = rng.below(word_count)
        base = stems[idx]
        if not base.islower() or len(base) < 5 or len(base) > 10:
            continue
        if len(suggest_words) < 130:
            wrong = mutate_one(base)
        elif len(suggest_words) < 180:
            wrong = mutate_two(base)
        elif len(suggest_words) < 190:
            wrong = mutate_one(base).capitalize()
        else:
            other = stems[rng.below(word_count)]
            if not other.islower() or len(other) > 6:
                continue
            wrong = base[:4] + other[:4]
        if wrong.lower() in lower_stems or wrong in suggest_seen:
            continue
        suggest_seen.add(wrong)
        suggest_words.append(wrong)

    sample_words = common_edges(accepts_words[:120] + suggest_words[:60])

    write_bytes(out / "heavy.aff", ("\n".join(aff_lines) + "\n").encode("utf-8"))
    write_bytes(out / "heavy.dic", ("\n".join(dic_lines) + "\n").encode("utf-8"))
    write_bytes(
        out / "heavy.accepts.words",
        ("".join(f"{w}\n" for w in accepts_words)).encode("utf-8"),
    )
    write_bytes(
        out / "heavy.suggest.words",
        ("".join(f"{w}\n" for w in suggest_words)).encode("utf-8"),
    )
    write_bytes(
        out / "heavy.words",
        ("".join(f"{w}\n" for w in sample_words)).encode("utf-8"),
    )


def generate_small(out: Path) -> None:
    make_plain(out)
    make_affixes(out)
    make_long_flags(out)
    make_num_flags(out)
    make_compounds(out)
    make_compounds_hu(out)
    make_replacements(out)
    make_turkish(out)
    make_8bit(out)
    make_broken(out)


def main() -> None:
    default_out = Path(__file__).resolve().parent / "tests" / "fixtures"
    parser = argparse.ArgumentParser(description="Generate deterministic synthetic Hunspell fixtures.")
    parser.add_argument("--out", type=Path, default=default_out)
    parser.add_argument("--heavy", action="store_true")
    parser.add_argument("--heavy-only", action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    if not args.heavy_only:
        generate_small(out)
    if args.heavy or args.heavy_only:
        make_heavy(out)


if __name__ == "__main__":
    main()
