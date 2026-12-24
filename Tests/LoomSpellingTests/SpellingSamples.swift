import LoomSpelling
import XCTest

enum SpellingSamples {
    static func dictionary(_ affixes: String, _ words: String) throws -> LoomSpellingDictionary {
        try XCTUnwrap(LoomSpellingDictionary(affixes: Array(affixes.utf8), words: Array(words.utf8)))
    }

    static func english() throws -> LoomSpellingDictionary {
        try dictionary("""
        SET UTF-8
        TRY esianrtolcdugmphbyfvkwz'
        NOSUGGEST !
        KEEPCASE K
        FORBIDDENWORD F
        ICONV 1
        ICONV ’ '
        REP 3
        REP f ph
        REP ^alot$ a_lot
        REP shun$ tion
        KEY qwertyuiop|asdfghjkl|zxcvbnm
        MAP 1
        MAP aá

        PFX U Y 1
        PFX U 0 un .

        SFX S Y 4
        SFX S y ies [^aeiou]y
        SFX S 0 s [aeiou]y
        SFX S 0 es [sxzh]
        SFX S 0 s [^sxzhy]

        SFX D Y 3
        SFX D 0 d e
        SFX D y ied [^aeiou]y
        SFX D 0 ed [^ey]

        SFX M N 1
        SFX M 0 's .
        """, """
        17
        a
        lot
        hello
        world/SM
        station/SM
        phone/SDM
        tie/USD
        party/SM
        box/SD
        London/M
        NASA/M
        OpenOffice/M
        kPa/K
        damn/!
        undoubted/F
        doubt/USD
        café
        """)
    }

    static func russian() throws -> LoomSpellingDictionary {
        try dictionary("""
        SET UTF-8
        TRY оаитенрсвйлпкьыяудмзшбчгщюжцёхфэъ

        SFX A Y 5
        SFX A а ы а
        SFX A а е а
        SFX A а у а
        SFX A а ой а
        SFX A а 0 [^к]а

        SFX V Y 4
        SFX V ть л [аеиоуыюя]ть
        SFX V ть ла [аеиоуыюя]ть
        SFX V ть ю [ая]ть
        SFX V ть ет [ая]ть
        """, """
        10
        машина/A
        лампа/A
        Москва/A
        делать/V
        гулять/V
        привет
        кто
        то
        либо
        по-русски
        """)
    }
}
