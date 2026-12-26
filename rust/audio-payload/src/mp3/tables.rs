pub(super) const LONG: [[usize; 22]; 9] = [
    [
        4, 4, 4, 4, 4, 4, 6, 6, 8, 8, 10, 12, 16, 20, 24, 28, 34, 42, 50, 54, 76, 158,
    ],
    [
        4, 4, 4, 4, 4, 4, 6, 6, 6, 8, 10, 12, 16, 18, 22, 28, 34, 40, 46, 54, 54, 192,
    ],
    [
        4, 4, 4, 4, 4, 4, 6, 6, 8, 10, 12, 16, 20, 24, 30, 38, 46, 56, 68, 84, 102, 26,
    ],
    [
        6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 46, 52, 60, 68, 58, 54,
    ],
    [
        6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 18, 22, 26, 32, 38, 46, 54, 62, 70, 76, 36,
    ],
    [
        6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 46, 52, 60, 68, 58, 54,
    ],
    [
        6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 46, 52, 60, 68, 58, 54,
    ],
    [
        6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 46, 52, 60, 68, 58, 54,
    ],
    [
        12, 12, 12, 12, 12, 12, 16, 20, 24, 28, 32, 40, 48, 56, 64, 76, 90, 2, 2, 2, 2, 2,
    ],
];
pub(super) const SHORT: [[usize; 13]; 9] = [
    [4, 4, 4, 4, 6, 8, 10, 12, 14, 18, 22, 30, 56],
    [4, 4, 4, 4, 6, 6, 10, 12, 14, 16, 20, 26, 66],
    [4, 4, 4, 4, 6, 8, 12, 16, 20, 26, 34, 42, 12],
    [4, 4, 4, 6, 6, 8, 10, 14, 18, 26, 32, 42, 18],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 32, 44, 12],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
    [8, 8, 8, 12, 16, 20, 24, 28, 36, 2, 2, 2, 26],
];
pub(super) const LENGTHS: [(usize, usize); 16] = [
    (0, 0),
    (0, 1),
    (0, 2),
    (0, 3),
    (3, 0),
    (1, 1),
    (1, 2),
    (1, 3),
    (2, 1),
    (2, 2),
    (2, 3),
    (3, 1),
    (3, 2),
    (3, 3),
    (4, 2),
    (4, 3),
];
pub(super) const RAISED: [usize; 22] = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 3, 2, 0,
];
pub(super) const COUNTS: [[[usize; 4]; 3]; 6] = [
    [[6, 5, 5, 5], [9, 9, 9, 9], [6, 9, 9, 9]],
    [[6, 5, 7, 3], [9, 9, 12, 6], [6, 9, 12, 6]],
    [[11, 10, 0, 0], [18, 18, 0, 0], [15, 18, 0, 0]],
    [[7, 7, 7, 0], [12, 12, 12, 0], [6, 15, 12, 0]],
    [[6, 6, 6, 3], [12, 9, 9, 6], [6, 12, 9, 6]],
    [[8, 8, 5, 0], [15, 12, 9, 0], [6, 18, 9, 0]],
];
pub(super) const CODES: [&str; 16] = [
    concat!("g0bg0fg0dg0eg07g05f09f06f03f0af0ce02e01e04e08b00"),
    concat!("d11d01c10b00"),
    concat!("g22g02f12f21f20d11d01d10b00"),
    concat!("g22g02f12f21f20d10c11c01c00"),
    concat!("i33i23h32g31h13h03h30h22g12g21g02g20d11d01d10b00"),
    concat!("h33h03g23g32g30f13f31f22f02e12e21e20d01c11d10d00"),
    concat!(
        "k55k45k54k53j35j44j25j52i15i51j05j34i50j43j33i24i42h14h41h40i04i23i32i03h13h31h30h22g12f21g02g20e11d01d10b00"
    ),
    concat!(
        "l55l54k45j53k35k44j25j52j05i15i51j34j43j50j33i24i42i14h41i04i40i23i32i13i31i03i30g22g02g20e12e21c11d01d10c00"
    ),
    concat!(
        "j55j45i35i53j54j05i44i25i52i15h51h34h43i50i04h24h42h33h40g14g41g23g32f13f31g03g30f22f02e12e21e20d11d01d10d00"
    ),
    concat!(
        "l77l67l76l57l75l66k47k74k56k65k37k73k46l55l54k63j27j72k64k07j70j62k45k35j06k53k44i17i71j36j26k25k52j15j51k34k43i16i61i60j05j50j24j42j33j04i14i41i40",
        "i23i32i03h13h31h30h22g12g21g02g20e11d01d10b00"
    ),
    concat!(
        "k77k67k76k75k66k47k74l57l55k56k65j37j73j46k45k54k35k53i27i72j64j07h71i17i70i36i63i60j44j25j52j05i15h62i26i06h16h61i51i34i50j43j33i24i42i14i41i04i40",
        "h23h32g13g31h03h30g22f21e12f02f20d11d01d10c00"
    ),
    concat!(
        "k77k67j76j57j75j66j47j74j65i56i37j73j55i27i72i46i64i17i71j07j70i36i63i45i54i44j06j05h26h62h61i16i60i35i53i25i52h15h51h34h43i50i04h24h42h14g33g41g23",
        "g32h40h03g30f13f31f22e12e21f02f20e00d11d01d10"
    ),
    concat!(
        "tfetfcsfdredqffqefqdfqeeqcfqdeqbfqfbqceqdcrafre9pecpddqfaqcdpbepebp9fpf9peapbdpdbp8fpf8pccqaeq9ep8eq7fq7eof7odapadpbcpcbpf6o6foe8o5fo9dod9of5oe7oac",
        "obbo4fof4pcape6of3n3fo8dod8n2fnf2o6eo9cn0foc9o5enabo7dod7n4eoc8od6n3enb9o9boaam1fmf1mf0nbane5ne4n8cn6dne3me2n2en0em1eme1ne0n5dnd5n7cnc7n4dn8bnb8nd4",
        "n9ana9n6cmc6m3dnd3n7bm2dmd2m1dmb7n5cnc5n99n7amc3na7n97m4bld1m0dmd0m8ama8m4cmc4m6bmb6l3cl2clc2l5bmb5m89l1clc1m98m0clc0mb4m6ama6m79l3blb3m88m5al2bma5",
        "m69la4m78m87l94m77m76kb2k1bkb1l0blb0l96l4al3ala3l59l95k2aka2k1aka1l0al68ka0l86l49k93l39l58l85l67k29k92l57l75k38k83l66l47l74l56l65l73j19j91k09k90k48",
        "k84k72l46l64j28j82j18k37k27j17j71k55k07k70k36k63k45k54k26k62k35i81j08j80j16j61j06j60k53k44j25j52j05i15i51j34j43j50j24j42j33i14h41i04i40i23i32h13h31",
        "h03h30h22g12g21g02g20e11e01d10b00"
    ),
    concat!(
        "nffnefnfendfmeenfdncfnfcndenednbfmfbncenecmddmafmfambemebmcdmdcm9fmf9meambdmdbm8fmf8mccm9eme9m7fmf7madmdambcm6fnaen0flcblf6m8eme8m5fm9dlf5l7ele7lac",
        "lcalbbmd9m8dl4flf4l3flf3ld8le6l2flf2m6emf0l1flf1l9clc9l5elablbale5l7dld7l4ele4l8clc8l3el6dld6le3l9blb9l2elaale2l1ele1m0eme0l5dld5l7clc7l4dl8bkd4lb8",
        "l9ala9l6clc6l3dkd3kd2l2dl0dk1dk7bkb7kd1l5cld0kc5k8aka8k4ckc4k6bkb6l99l0ck3ckc3k7aka7ka6lc0l0bjc2k2ck5bkb5k1ck89k98kc1k4bkb4k6ak3bk79jb3k97k88k2bk5a",
        "jb2ka5k1bjb1kb0k69k96k4aka4k78k87k3aja3j59j95j2aja2j1aja1k0aka0j68j86j49j94j39j93k77k09j58j85j29j67j76j92i91j19j90j48j84j57j75j38j83j66j47i28i82i18",
        "i81j74j08j80j56j65j37j73j46i27i72i64i17i55i71j07j70i36i63i45i54i26i62i16j06j60i35h61i53i44h25h52h15h51i05i50h34h43h24h42h33g41h14h04g23g32h40h03g13",
        "g31g30f22f12f21f02f20d11e01e10d00"
    ),
    concat!(
        "leflfeldflfdlcflfclbflfbkaflfal9flf9lf8k8fk7fkf7k6fkf6iffk5fkf5j4fjf4jf3jf0k3fqcerecrddpdepe9qeaqd9oeepedpebobeocdpdcpdboaeoccpadpdap7epacocapc9p7d",
        "o5enbdif2j2fj0fi1fif1n9eobcocbo8eoe8o9doe7obbo8dod8o6ene6n9coabobaoe5od7n4eoe4o8cnc8n3en6dod6o9bob9oaane1nd4ob8oa9n7bob7od0me3n0ene0n5dnd5n7cnc7n4d",
        "n8bn9an6cnc6n3dn5cnc5m0dn8ana8n99n4cnb6n7am3cn5bn89m1cmc0n98n79le2m2em1emd3m2dmd2md1m3bn97n88l1dmc4m6bmc3ma7l2cmc2mb5mc1m0cm4bmb4m6ama6lb3m5ama5l2b",
        "lb2l1blb1m0bmb0m69m96m4ama4m78m87la3m3am59l2am95m68la1m86m77l94m49m57l67ka2k1al0ala0l39l93l58l85k29k92l76l09k19k91l90l48l84l75l38l83l66l28k82l47l74",
        "k18k81k80l08l56k37k73l65l46k27k72l64l55k07j17j71k70k36k63k45k54k26j62j16j61k06k60j53k35k44j25j52i51j15j05j34j43j50j24j42j33i14i41j04j40i23i32h13h31",
        "i03i30h22g12g21g02g20e11e01d10b00"
    ),
    concat!(
        "iefifeidfifdicfifcibfifbhfaiafi9fhf9hf8i8fi7fhf7h6fhf6h5fhf5h4fhf4h3fhf3h2fhf2hf1i1fif0j0fleeldeledlceleclddlbeleblcdldclaelealbdldblccl9ele9ladlda",
        "lbclcbl8ele8l9dld9l7ele7lacefflcalbbl8dld8m0eme0l0dke6l6el9ckc9k5ekbake5labl7dkd7ke4k8ckc8l4el2ek3ek6dkd6ke3k9bkb9kaake2k1eke1k5dkd5k7ckc7k4dk8bkb8",
        "kd4k9aka9k6ckc6k3dkd3k2dkd2k1dk7bkb7kd1k5ckc5k8aka8k99k4ckc4k6bkb6ld0l0ck3ckc3k7aka7k2ckc2k5bkb5k1ck89k98kc1k4blc0l0bk3blb0l0ak1ajb4k6aka6k79k97la0",
        "l09k90jb3j88k2bk5ajb2ka5k1bkb1k69j96ja4k4ak78j87j3aja3j59j95j2aja2ja1j68j86j77j49j94j39j93j58j85j29j67j76j92j19j91j48j84j57j75j38j83j66j28j82j18j47",
        "j74j81k08k80j56j65j17k07k70i73j37j27i72i46i64i55i71i36i63i45i54i26i62i16i61j06j60i35i53i44i25i52i15j05j50h51i34i43h24h42h33h14h41i04i40h23h32g13g31",
        "h03h30g22f12f21g02g20e11e01e10e00"
    ),
];
pub(super) const HALF_WINDOW: [i32; 257] = [
    0, -1, -1, -1, -1, -1, -1, -2, -2, -2, -2, -3, -3, -4, -4, -5, -5, -6, -7, -7, -8, -9, -10,
    -11, -13, -14, -16, -17, -19, -21, -24, -26, -29, -31, -35, -38, -41, -45, -49, -53, -58, -63,
    -68, -73, -79, -85, -91, -97, -104, -111, -117, -125, -132, -139, -147, -154, -161, -169, -176,
    -183, -190, -196, -202, -208, 213, 218, 222, 225, 227, 228, 228, 227, 224, 221, 215, 208, 200,
    189, 177, 163, 146, 127, 106, 83, 57, 29, -2, -36, -72, -111, -153, -197, -244, -294, -347,
    -401, -459, -519, -581, -645, -711, -779, -848, -919, -991, -1064, -1137, -1210, -1283, -1356,
    -1428, -1498, -1567, -1634, -1698, -1759, -1817, -1870, -1919, -1962, -2001, -2032, -2057,
    -2075, -2085, -2087, -2080, -2063, 2037, 2000, 1952, 1893, 1822, 1739, 1644, 1535, 1414, 1280,
    1131, 970, 794, 605, 402, 185, -45, -288, -545, -814, -1095, -1388, -1692, -2006, -2330, -2663,
    -3004, -3351, -3705, -4063, -4425, -4788, -5153, -5517, -5879, -6237, -6589, -6935, -7271,
    -7597, -7910, -8209, -8491, -8755, -8998, -9219, -9416, -9585, -9727, -9838, -9916, -9959,
    -9966, -9935, -9863, -9750, -9592, -9389, -9139, -8840, -8492, -8092, -7640, -7134, 6574, 5959,
    5288, 4561, 3776, 2935, 2037, 1082, 70, -998, -2122, -3300, -4533, -5818, -7154, -8540, -9975,
    -11455, -12980, -14548, -16155, -17799, -19478, -21189, -22929, -24694, -26482, -28289, -30112,
    -31947, -33791, -35640, -37489, -39336, -41176, -43006, -44821, -46617, -48390, -50137, -51853,
    -53534, -55178, -56778, -58333, -59838, -61289, -62684, -64019, -65290, -66494, -67629, -68692,
    -69679, -70590, -71420, -72169, -72835, -73415, -73908, -74313, -74630, -74856, -74992, 75038,
];
