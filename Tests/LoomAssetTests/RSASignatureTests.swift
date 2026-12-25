import Foundation
import LoomAssetWire
import LoomWireBytes
import XCTest
@testable import LoomCMSVerifierServer

final class RSASignatureTests: XCTestCase {
    private struct BoundaryVector {
        let name: String
        let size: Int
        let multiplier: UInt64
        let shiftBits: Int
        let minus: UInt64
        let exponent: [UInt8]
        let signatureBase64: String
    }

    private static let digest: [UInt8] = Array(1...32)
    private static let digestInfo: [UInt8] = [
        0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20
    ]

    private static let vectors: [BoundaryVector] = [
        BoundaryVector(
            name: "r61_128_e3", size: 128, multiplier: 1, shiftBits: 1024, minus: 179, exponent: [3],
            signatureBase64: "ZAi6HVbAr1vtWS+qjsz4l7IuYziwMKygiLwhBaqi/X+24v5yKQGntb+oT6kXgZPtREoykCW2xj7prq9B1qCb9eusBZAN1qYDYONbg58kmwFXJRSpIyF1Wx+wGN9Yrp1piJq4OC2OgB1fDWEdll++PVfKFgN4ynb4n36z+P2bNJk="),
        BoundaryVector(
            name: "r61_129_top01_e17", size: 129, multiplier: 2, shiftBits: 1024, minus: 2673, exponent: [17],
            signatureBase64: "AXLDwDMnvOx9JVrCukYDqXyemBU5l8PPHALvu47+/L7FcjJXrwdQVm/ylvxPI5pXFTxSqHWKQ99/DOL+uIgJFgO/GsjghmadXoCNUF/wO9pj+79bxQGagmz40vRyDx7rvULZkpkYQEPtUTXc7cw+XShrC+xVWeTN524NXRe0Lwv9"),
        BoundaryVector(
            name: "r61_229_top1_s63", size: 229, multiplier: 2, shiftBits: 1830, minus: 2379, exponent: [1, 0, 1],
            signatureBase64: "dCQIayJPVulw/mTFSktzQ8lkJvL9tPubow+Z1+VgtClIpVlMLnZYkZ29kefY4zONiMtSkUWUOsSmFViHiokDA10r8xAe1af211BF89r0AcBLMD2gCigLCOuyXIPZEGH/z+JoM//p9SUpBQxDR+RyvbHSWfjH+v8oQQQQ/96PU1ozi5tgVV+0aMWZ+yorNWDgoPI08IodsvXHQDuKjSMAemfsMoq1h2JoxmxGxTX9NVoyOcsS/fWqUle5gsnwQDeyr5HrQgaJEFc3XA7ShyeQ2Y07r11jOGlSKKdIE2eki7iT4SvI+A=="),
        BoundaryVector(
            name: "r61_230_top4_s61", size: 230, multiplier: 5, shiftBits: 1830, minus: 189, exponent: [23],
            signatureBase64: "ADgSPJ9bRQ4ljAk3nApdOIyjvTeKomgVtQJN9Gz6gzwNS2RytRMjOYK/eunpSJq/+/3J4dwFz1e+jFBz8c3FMiLGxLoDd2vsvGX0XXR/0Nv7uv7fTv3uSxookH1f1a2t3Y2OyMXlszEmlu2UagcPWBDkBZMZcVtjk4Keq+lx4hqONryuZo6SNI5KjRc3lUvWsLXvBFRxyleOjzKJQ7BT0dbt8YJP8pvRdODyhokMND0O4dX40lpeL9HfDgWNCyhNl1eOxKk6CLDvEMgZiMOFQ0wsBirdkZHdU0bhMLDI7SZLj55DVww="),
        BoundaryVector(
            name: "r61_244_overflowTop", size: 244, multiplier: 1, shiftBits: 1952, minus: 3479, exponent: [1, 0, 3],
            signatureBase64: "y7PEinY+RrtFtUvuqpwZcD8VCG+t2iXveO7Jlg4Ndylv/7TnIEgwNLQe2O0jgSCfzPihYG3xKigGnE2DL05oaTjNgeFLw6YiQFhCPxuor7Xyk8k9QTIotsD+09iyAIw0FMWohpmxT0u4A/hbKIj7EBOuqcqT8/fkQb58Zujp0SlAHrJ/Jg5B6gC8GM0Fpinf/exj2RjonEU0NcfMaQXIMNoa+SLxffbdS1h4LHl/T75A/cOniBiQA0unKs4GC2l8KgCpJR//hDEn9299xbB/B6SQ5z8kNJrufyQgI6vYOPnEGIaR7F3MQv+XauEZnpSQhqgzdg=="),
        BoundaryVector(
            name: "r61_255_tier1_edge", size: 255, multiplier: 1, shiftBits: 2040, minus: 359, exponent: [1, 35, 69, 103, 137, 171, 205, 239],
            signatureBase64: "boAYwr5fHM3hyjfiUdXH5Y3AFI1cGD35mTAvuKRn0mYiDzvDFu30S49lFiQ8OKCQMgwGT11zPBz8DITsxubvmX1O5yim2uxe51EzjyhBMo3aTtN4MQ5Bvd6oOWndWgrNAKObGUo28+wjWcmAKkgs88gdyDj0wXP7kxgF3WWGHxOTgWCfE+uoax/p1l6RBqtdgdTxfr75JRkBtJV6feumn/yqu2vyQc6bxWI+Mq5MhfrxtsUJfWSlF09KbqpnQETmxYp0g/W+Fc2sr9k1reT2vdrWPx9vsGbRabvBuD7/kngn6e+vQdC0ft07uYO0vwPZGHsCaLEE90dkCp65x5jX"),
        BoundaryVector(
            name: "r61_256_tier1_max", size: 256, multiplier: 1, shiftBits: 2048, minus: 2543, exponent: [255, 255, 255, 255, 255, 255, 255, 255],
            signatureBase64: "pLYWc51TEDddCIM9lbAqcV8yR1ImdjzmKwSLvVyIeizp9dAGRF1kreD0svVUON7SzNlD5E+lNmtoiP9ugMpXBkEC4kLhvYIpTCZPlEZJ4vqesG4mijkK/PI/sxP2MAlQfI+lhpgy+U8Cc6QPWhqWbwWOI75XId3RXlXqgwGygWQIG3o07ZnfYAwZWltY8bvTPxU+JbtuqKOCCoj1nuXdd8I6va2vkvQjnrOrB7H8/sQbWTM58B4ucPzFthyeL9ANCoklAEZ7Lhrk9EqAyuej49vwaH0OACjZKxkJNXBY2xMFC7Z46gOdCWt4E/x9op7U9QhzDyeZGxFWqe1vLNaFrg=="),
        BoundaryVector(
            name: "r61_257_tier2_min", size: 257, multiplier: 1, shiftBits: 2056, minus: 1037, exponent: [1, 0, 0, 0, 1, 0, 1],
            signatureBase64: "jGMmCpOZcvhVjx8ypmLZeArNYGpMLLVJeEWTfX2k5/gsaYsjy1UBu8YDxEzTFyNClXlSQBHfTjiNpekH1MlvQijqrNvv4YokpaJFKWu6Xk3f9XzTB/Eo3v+CbCyeCeUUmKo52E9b6muR8SK5j2sbqYidg4gpFU5Mu/jj8nBoKCcWxIEDR/dA18PKAE+7SCrNlUso1jZKCB8eU2GfxYqZXYAQ8uTnh7S15L3X1GpPW5U1Xsl69E1FjCrWt/T8sqLIIpTSH1oN0LTMbQvPRrUPsIAg3OGMiyI6Bdq9/KoyEOIaYioqiBEpld0VJTYDq75HyS9GV1TokHHq5excvgVCuXQ="),
        BoundaryVector(
            name: "r61_384_3072bit", size: 384, multiplier: 1, shiftBits: 3072, minus: 2165, exponent: [170, 170, 170, 170, 170, 170, 170, 171],
            signatureBase64: "4nabm4e3IwU3EaJNsLJM31ERIVZ343vBYY3IoWn+k+e2OoPoQxmu9xWoQ0ew5v3dPCVsquyOp5PdF5uih0+o4b7JTkbAPy60G9TT/+UvBgggNrDceuqoiEk2RXIOYGvnmCdJf54Z4xAvyqtL2s4xsTdyQDZeemtENOKDidhp2678MweOR6pV7oaVLJ/v0vEuVzJI6XxmTYFAQ0ty7Jb29/Ix9TzhkTEAU7AA4RQ4PQP+BypV52L8wHQEh5za9b1uh9s5aElVlKw/w+tiMscfF8B+5bfftp9/WmWtDh+gHZSEkp3wdqiX9YfF7SfMH0QeJm/4By5amzBovTThHlqHJbiAbB3cVoFbC1MT+dYQbgNH0VN1dN9ASY/c7VR59xeG0xewuKqUXSA39QDf47AIeEI6DGOcfPKD9NEMOyw6Sjx9UAXjOO3WUG1kjWDlQb/YOsiVFD/jbxMMBygv+tLYkoLejlsp44/tXkg3Q/pp27Q/HlMEz05/+8x5L6VttEpd"),
        BoundaryVector(
            name: "r61_479_near_cut", size: 479, multiplier: 1, shiftBits: 3832, minus: 789, exponent: [7],
            signatureBase64: "cEfh81PiKsSeh7Bzh81SWqUY4tzcW0XVerAjlT7VOUo1LXNUpC/SOVsUadtoqeQpcKdN1wVieuj8cE76FtkZRJ9jqv3UIDrv3P6tTkIIo0pckwgHU3UtLg7X4JIwnJdrsv+0QfffwskMapp9WEFClBiIgd7anrm0tLdq7hljo/kKz6vwFvIyWsaFA1juY0Pg9VnKc24yzmDmqx1T7/I+2jPy2SgGkSD2Y9lDHsFDx5i0PqQlXPURbOt/fNLfiRT3/CClWyqOnBlFnPe1K+daqr+p+E7G6f1QDta28xQ6Sc+968GzJfOrOZwOS4RHX6/+SRtH8MbbzgSxAWtxzjz7Nxh5dcrCB8hG9MYGiws2VUAlXtJ0jwHy2tWCJx+PCSugPEF/l/NG2RJpIGUYgstcJoIhQOM2x+yXj1NpOPTDmeKeAwP7FhtmwHJ749Bv8M3fr0kGS1Oor9fvqDjXWZJNfOTELLM0IE+tXN5liiPt0h0H5BkzYQDWEfT9GAmQI5Jf2RDaCzE7dqyIh61i/6WHXKFhaO8jyhRV0cYS2YnyBqn2/LFk0NhUqoBC5bbnX0skK6BbaLH3z/pe4u9bXi247xTFOwriFGKRmSo/no/0iFqrfsaYQx+Dq0NN1qjjQPE="),
        BoundaryVector(
            name: "r61_480_max_r61", size: 480, multiplier: 1, shiftBits: 3840, minus: 4953, exponent: [31],
            signatureBase64: "Mo7gLylBX9LP5KnB25FVnUPAdNTLgCCIYym4A3No/odM6HoxTMEX30tGMDSYpS0mYsDD3A78ZaeNaFHh3PXKzOR1RXRH/tdFH9mjpC7rdh0F5KpVSWAW7x0dOsVY/Gl7UcEIeYsMtRCLEWuNv+plKylKEAuJJDOgjpzj9ShMmyKfZzX4K+aWA2NeIiAFFJGYRSJREhC37Kel/GYd2EUB29ddfrUSLL2AruP1kDN0VU0thZvIJAv9RnOmfxCLh8oIbU+I/mHkdxe5nPBb4D70pvsMjEFqssUVEtw2XtPU9xP9CZqgBgJ2DWuW7G7lFCOmR+TkeshyLjBkIqMN1yIWqErMqYkv7pN+RcheYlYRKhAOd++qQ9N6g+UOxB9kON0IfDE1JlIU3wEyU4PPB3YtVdU/hQKCo+L8y5xcb/F81m8CMzdGXrK5x80bw+NZOfBs2hI29NUfK2PZNImyi7pBfrXnorYq13jyjpxYEVTbHRuMHxLuSxm/0zmF7UjSTuHzvy4hYfXRgOo2NB8J0sxiE19ZOeb1QQlnGjiVYjhytBcHgFDAK5kQO0wpvr9cHzk0TbZfmYAJ3pRX2jmKvl24+w4BrbJ9Q0tX8g+na/rbin9ch9aVM8iRmuv2HlCZmgPJ"),
        BoundaryVector(
            name: "r60_481_min_r60_top1", size: 481, multiplier: 2, shiftBits: 3840, minus: 421, exponent: [1, 0, 1],
            signatureBase64: "AB56MQmlNL4H5z+dIxyYOASsv/V4GtVnQrh0VEL1zsLEuDfq3oKxszPJa/dFCQKUPuWahKz0IqjUcSPq26X0dMCrd8ni9YN7QYScdoGEjiopKrmnvbC9aDUj5Yy9kFPTjC1oG4XVCzAH0IfaA2l78yArsRyiAISQq/b6JUfrskD1s0cw7KQ1DumnkEeS2ClPQdAHOULZiiiO2acx9of2wWc5axj1LJeZ7numCMvV6/581bnHMNx0IQoygriSt8KvIQjFZnKwFXceC1I5DqkIhIceU1UVH3BufMr5FVe10h4q/nc50KvCN1T7HMeqg5C3iG2JxCThpu3C3g9HFvsSK1It3TBLNvg0jtxplNnjc1B69pF3xpdvy0nAPLYKl4fqCfjGKGMg8PN8/lx9DHu30ezauANY6QeFQhVUQo/mL/kmA3PXhe4Y/wp8W060HnlzvCkiU/jnb77J9PngHHuto728iozPYXd1U1GbHmdXVQfJEQw9A7jIDmIuDq0jkguTcTEoZoKsKpi2W4qSgONsI00bPjTfcZfpHGxpyfuKl/SpbOyFHARsiI+Vvxpcauh2nYlmOsrVrfmXifXQRiPSTFdg8ShRIEfHPPyx0pNuhLTnUvw2HvpnX8BbzE7mSsss7A=="),
        BoundaryVector(
            name: "r60_481_top8_s60", size: 481, multiplier: 9, shiftBits: 3840, minus: 3461, exponent: [11],
            signatureBase64: "BKrj1zcGubeK2WnTMXttQ1b1M8XIVrcx5SY6IPW6ECdpBwCeSOq/rJGQEUz/BQPsF59j+epR1ix8FlvhTjVxpJZiKkwmhjrHIzjFrD5ZflTSUzRTwJRKulTQo5QQdIWdOxFsCDmeVpNRTWGUenCIUPGaJ7EtyneJ6p13LF47TUy8uRGGT/Gh7p9GVnVYMZCfjWB74Nqfp8cSnMkDuWNPyiBLwlOHBP6IdJnJjRDp2uXLysR9ua5ZV3n3LTK7U89vnpLCX5qqdxYsqKiIOFMnH9A/bpUCrSJSQ5Q6QNJ5N+ZnPrFRQYZJRCdNNbn20N4XIXFFHQyVJCjP0dP/TAma6JKQ6aMZbJZvlotWWaQCp/jjXvxOi2sYsZ+YP2CcG4ylRV3nqcrgwZRmTZdjskI2fRRDTvi+MYxyRCJrj/xUQaoC6g91HxeeceIyd3uaGLYJHHUJyXDRP01DLOyWaZ0Hmw6j4nq/11UX3GKRCSykrwcWutuhjNBxMDIk1gKcHKknwmMQBy70VcU5cJTJY+aB1ITqOjCVnJQEmhY6DzLu8939NVxOap2lbjC21cmmqbg0mLTG7rvMqU1bRYyc//W/QnaxAm9WQd6kfK3gP3edoR5cSiX4Cn9q5jrMLyOaFGyn0Q=="),
        BoundaryVector(
            name: "r60_487_unaligned", size: 487, multiplier: 1, shiftBits: 3896, minus: 2057, exponent: [1, 1],
            signatureBase64: "5qWfkDMJI486KxwAxK2VpS8w+PAs4TIEEXrFFgDSVnn7ePytJIdwAYp3sGQjINNUKseXfh1Dx1nhl2PnuaFEtJUFMBPZr/JJysoJYFy6Vdl7DkDH4E/v2LWuqcB9M4YQ8xUTi5Iqrle2JcRr59gvshbX+mvMyzYu5nD6xAvRLQA6s1jY30eJm67xgjlx+8pAgN1L1itHqXmF8pRJRnLYiF2N/ABSihDggbe2QA/eQAusXZTXyrTD1m5bfdXS692KLlDSlXNM29kX1cpX38OAUq2tBnNpVQcxye0JBaB2z6MuImWCAAyr6Y8fej5SEYkGO3vqfiBtGT36PaSgel22ZBFkViDWsCIlngP4l4EuN36MMDtu61hN3x4OZTHBxoRpLrhc9KpikkLWmEJrgxCNEn6vb3JFLPBUZKbcNwEkj3lxv7VymUokjbC1lxeB2i2rMz2Ma/ZpBTHlCMBrfchS45C/Jdb14ZawqIQzpfW4Ek2RU9dfRGh350qG84CfAKmaJBxGLjt/Za3myqBXlR4Ryc5Jf+PGBeXUPbPvzH7qEoiqy3wJ3HftX3tgiKyMdSOYqeHJmZDvwNSnnAVp61LUgSbX096aaHpr97c4ClBwkReDR+kgcPFQXcwpWGx/0oTOiSCZchVpEQ=="),
        BoundaryVector(
            name: "r60_495_overflowTop", size: 495, multiplier: 1, shiftBits: 3960, minus: 13013, exponent: [1, 35, 69, 103, 137, 171, 205, 239],
            signatureBase64: "fsHSa9x+wExNJ/K0CZ1qQqsdHF/id4cRhSDV7rBH23hrMfJuVR8s0IE89aH/nKLlMx1L3aYoYsSu8MT2xRsMaXS04DQS4oV3oHr63l4YfJLovaZKbFh6L+2o+oav+cHL3GhRZPTBd1qTPtzd3Wb9LcN/5Ytf3GyvgmGqS7a7wU2oXjzlKiMU9XY/Mm8lswtnoddFq5qygXE9NonqGvWVm/928NLFdA2swsyyGVE8f2JQZ2321ZZ5jCW8XM+bR4YDPU5/w1jfPrut3H67scURQzUmAzoX44xobOuXKa9ON8rC2bXZj4PpqQVo0OQb/oG2KkCsmaphrRDGoRibgUHhvMjRxaHshdSyOFcnwCvcdBsI/mj/0/zskXaU0BjA9sbXcvGrRgcnWstHzS2Dqog+nblmoW8M5uJApZ3f1Fs1RfBBQ7hwCsLRcORVcv3Bf3vKnEDeRdnwY3rYDE+R6ZUpf6MAfGRyI1x1M9v92SD9xV9F7Gi0UpHQveMTQZr6YWn6Sz+cXAlHBjcaVnKCctOwitVDZI5+pFU4dbCXJyV85rjn0fAZHuTjSvuX6HANcmHdghxkmoRMkaAAILV9Tf24M45EbzR6rk3P3zox3xmYP6iC/lI61tjoD4HVGg7RkMMPBXxU31Q+R2S1p9u/rgf6"),
        BoundaryVector(
            name: "r60_599_load_edge", size: 599, multiplier: 1, shiftBits: 4792, minus: 4109, exponent: [128, 0, 0, 0, 0, 0, 0, 1],
            signatureBase64: "/lNpU9w+8/g1OjORSZPc15IM5arcJqIz/Pw0YEdtbQMOhCRBUIofnqadbVHbZhojw/dqOLdvyFq42GAcft38XRb9xjiYEQFZAkKxJpty2SP5/XGbPUKgSZiNX16ODbPzus409JfEqJfLIC0fZsMtwwF1xxSL7fpGFAgRUNooOWSl/Uc2jNQPO+2g0LBwTIcnKkEgMygHAUouns6DG4+zrwKG7I0OLzNHmi8B/wIY9G+QUZ1UyoJaYjDwUAnuwHoFRalR1Pw4th7OkQ77ontpIBkiWwkiizw/SX0HeykjdqCxMrnTHiMZIeP+BdCE7EXY1nWJ5bH1vMVy6w0lP3Ntr4bFKyG1c8Akgo6QGKdTsC7oTdtngbF+WFBcvN+QDF4Lz6qKoARB2rIRVxK9D5xo3dlwIGz/TZFl4lMIPJgYSDAFEOA8GnfVE8WRAG5gXO8AZNmeSv+hWMcW7CQfuaE3NkVrpI3Qcg8tem/z5z3GnwxvZayZTuSUfyrpFzD+mfIMF/+zLiP0+f21tIH+7sZgiuvTy4QoZkd0qN0zgDtGmUiKRr+QDqidJIDEoh0+Rf7hsCNMLtAUJGPaSnLg0TYolOH72cPo5n9vnFzYkFhYl42yWfwF4VRBKa1wf6wp1CGG2pC+WYfudmMy8UozL6TxTjZAE3yqzLmRbe+zhskAwEvA0xdfHZ3tWD+B7nXgxnh/v77I+5MZqS6FPfGfSJdRK0lPhKKjxEQhZA/oT83WyDWAxyc2h4BCUE9CO0dJfIyifhbeHN/MiwWXqjAVzvNBl12Po1Wjqag="),
        BoundaryVector(
            name: "r60_600_load_exact", size: 600, multiplier: 1, shiftBits: 4800, minus: 1727, exponent: [255, 255, 255, 255, 255, 255, 255, 255],
            signatureBase64: "i71uY9tAa5Mee3FlnFd6unT1ZTU2NgBhRUbSkJpsAer2qKs5hmfVE1o2kVvx98kExZ77obmwwM3J3RWyINF9KjOAN+xF6//c3bQNClY8U67fO2Oqd9TmLMbEw1hI1IVwRhr5pPxxCHVq09KO5tYqsWF5XlHDj4Kf8p1LEwPJZwoEFo5Xy5SH/B9WZDVR9P7GxNAMd7/gVd7Otetr08lto98kodOjOj3rtGcUFLeDW8gNuoboHDE+f7ygB7tSwiI+ILzikMKnwdZNaaSAzvsl2vBjGhEnUPXbqyK8MymNdEDZHcy1V+L5PiFbRL9VaGdBz/S3YQt1IhwUXJNm/DqR7HJ0rRIgB6BXVBZQDUMyNyEMe+TC1U8JJv9/38pY3bYSMQa1OLcpWPO9DGvMT7biJCa2oCRnI/RbVpy9ap19Ldqb9AuExVQtTfa3pvaHZp3C3abjmLlYqEQnKmUZaK3lK6X+373EcAVGRINjymj9exA5JnZoQXNhlTVjaMpSCcAVCsgVBAZ+6xjNUFEoSXuKanBXuE5T1TaT7nRszvkOf5R11afgnroUFDttEOXuhE3hPgO+D3+QLRRgTjfOxLIj003fWhCqSnhSQrZxrUP3EeQOTEhgdrnLrx3U3k/2hR/Gkzl2CXKfXLZbzbYsQMjNrQ3Lzhvrkc2nDvZzzY1u2Hh4cS0WwPFOtw02/TtTEPLMRtEypkSWppLwT9SFAU4VrGSawdDSgttGSQBUdewGRfdT+2TNT/zDCRaLYb8hdgM+7XcVprszx04SRXy7etmmlCPBJ+DcjTFQ"),
        BoundaryVector(
            name: "r60_1024_max_8192", size: 1024, multiplier: 1, shiftBits: 8192, minus: 2439, exponent: [1, 0, 1],
            signatureBase64: "EUun6+PYhk+xQUqrryU2OTKhzpYyi2OT/neqbXYrwS3/Q1GDukpzaUqySWrso6uL8/BkNYAxakJGstT52RSQ5jsKXajDAkrBuzFvgR7si0J67j4FQwlgJZmJ1FK+OKIeiEH6c1+EbXjel4ybdV9BaZ5DnCUWzcQ9RgKRuHyST9VYl/p8udpCJmTwHNBpdS5WshK/6FDYVqStx7sStn4H8XeVgUymi4XPZnBWm8JWBiajFGpGzSroKvzPezcHauOx1Rcr42BbekJUpKFS327o1U5zN7KBSfxatIkSqx+rETqye3LIHUqkOggS2eCrVIIyyhaUM7qBUB1D0hKPZU3bHdPIgz4ZD4A5dwGEvEJAT1y4TYrnabnHKw2/P6q97i9wCFo6NyqRIhuFT2sFnmyw5ksimO0ID2M62Sx+NxqzckHBcfFjKRNgaD6EDWuhZWGh18EbOr8E/pGRmP4bYydce+a9MJwM+x3Cdbje//qFavG8pp5C1NDhXkrV1Xi+VmXN4Tw0szaZsoFgYmrlB7s4TKTKe67ME56eC3HjhexGlfLEaoQkt9vkx/aXsn2LlVPL6UOJmXIWd4b5Yo5K00sVAUsF0OywxcadMDRGgGWrgezW6AB+7po2uIPdust9e09uO1lJY447krjXbDJ8mBYoMlJNmNhYtey5p7BWPsM0bGIlxoxUewEX7jtBeUuJODWOrTTumTnV6ie89VfZQ0hQUU9BmS5WQNGI2CQyZ0z4eEhXHp6wjGzDq2LvfGebw1hGqs9IBUIZM7whJSPXJO0pUA82XxKEal2PKKkTgVQq1lbPkpT4J2AwMJg6oo9wkXvAyJtxgVle7sR2HJaul/MD62uWTZ/gRKRBmoF0qWpnaJm42JDdv+/CNuH/SsjNty6rQFuOAnhu8K86DqNvHAgUyerYzBeATtlLFDtodp1rul6DKGXAL8B+jnlgy2FuUta6e/4iHKXExqxs1Zgq5Alb2Z2sUDDby0ASg0+g6Xt+P6vwbVsQrs17SPzKQWiSUqNLjuw/8WFJ5DZsQIg2OgipK2FjFXxzjUD79dUQWpmiOToAlw8bIor+HXGEQs5SbF8dHOcPW5/czXCHl/QcR2XNyrHRoAa444pe9vzSG4we+dRiISIfeCllHx+90aAXCZwSt93/WV9Mf2wCluPAqCUnCCSxfofhdLeTdD9Vdmys9rN+bHj9b9xjvMa/wOyAoqNFtbyZ36XfGAeu2O67OIY9xsKuisMhCOLu++Qc2UCkLg2JMIsG5zLCV1N4PJ1OSnOUY6TH11vtu6dIvwLnGQzAYiA7rNZuHdd05o2mgi0+0rCv3aF+B5+lMMo8BQwMsd+W8iinHiIl6e378ReXIj1vuA=="),
    ]

    private func buildModulus(size: Int, multiplier: UInt64, shiftBits: Int, minus: UInt64) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size + 1)
        let bitOffset = shiftBits & 7
        let byteFromEnd = shiftBits >> 3
        var shifted = multiplier << UInt64(bitOffset)
        var pos = size - byteFromEnd
        while shifted > 0 {
            bytes[pos] = UInt8(truncatingIfNeeded: shifted)
            shifted >>= 8
            pos -= 1
        }
        var borrow = minus
        var idx = size
        while borrow > 0 {
            let cur = UInt64(bytes[idx])
            let sub = borrow & 0xff
            borrow >>= 8
            if cur >= sub {
                bytes[idx] = UInt8(cur - sub)
            } else {
                bytes[idx] = UInt8(cur + 256 - sub)
                borrow += 1
            }
            idx -= 1
        }
        return Array(bytes.dropFirst())
    }

    private func referenceVerify(_ signature: [UInt8], digest: [UInt8], modulus: [UInt8], exponent: [UInt8]) -> Bool {
        let size = modulus.count
        guard (128...1024).contains(size), size > 128 || modulus[0] >= 0x80,
              signature.count == size, digest.count == 32,
              !exponent.isEmpty, exponent.count <= 8, exponent[exponent.count - 1] & 1 == 1 else { return false }
        let count = (size + 7) / 8
        guard let modLimbs = Modulus.limbs(modulus, count: count),
              let sigLimbs = Modulus.limbs(signature, count: count),
              let expLimbs = Modulus.limbs(exponent, count: 1),
              expLimbs[0] > 1,
              let ring = Modulus(modLimbs),
              Modulus.less(sigLimbs, ring.limbs) else { return false }
        let expectedBytes = [0, 1] + [UInt8](repeating: 0xff, count: size - 3 - Self.digestInfo.count - 32) + [0] + Self.digestInfo + digest
        guard let expected = Modulus.limbs(expectedBytes, count: count) else { return false }
        return ring.leave(ring.power(ring.enter(sigLimbs), expLimbs)) == expected
    }

    private func paddedSlice(_ bytes: [UInt8], prefix: [UInt8] = [0xde, 0xad, 0xbe], suffix: [UInt8] = [0xef, 0xca]) -> ArraySlice<UInt8> {
        let combined = prefix + bytes + suffix
        return combined[prefix.count..<(prefix.count + bytes.count)]
    }

    func testBoundaryModuliRadicesAndExponentPaths() throws {
        for vector in Self.vectors {
            let modulus = buildModulus(size: vector.size, multiplier: vector.multiplier, shiftBits: vector.shiftBits, minus: vector.minus)
            let signature = [UInt8](try XCTUnwrap(Data(base64Encoded: vector.signatureBase64), vector.name))
            XCTAssertEqual(modulus.count, vector.size, vector.name)
            XCTAssertEqual(signature.count, vector.size, vector.name)

            XCTAssertTrue(RSASignature.verify(signature, digest: Self.digest, modulus: modulus, exponent: vector.exponent), vector.name)
            XCTAssertTrue(RSASignature.verifyPortable(signature, digest: Self.digest, modulus: modulus, exponent: vector.exponent), vector.name)

            let sigSlice = paddedSlice(signature)
            let modSlice = paddedSlice(modulus, prefix: [0x11], suffix: [0x22, 0x33, 0x44])
            let expSlice = paddedSlice(vector.exponent, prefix: [0x55, 0x66, 0x77, 0x88], suffix: [0x99])
            XCTAssertTrue(RSASignature.verify(sigSlice, digest: Self.digest, modulus: modSlice, exponent: expSlice), vector.name)
            XCTAssertTrue(RSASignature.verifyPortable(sigSlice, digest: Self.digest, modulus: modSlice, exponent: expSlice), vector.name)

            if vector.size <= 480 || vector.exponent.count <= 3 {
                XCTAssertTrue(referenceVerify(signature, digest: Self.digest, modulus: modulus, exponent: vector.exponent), vector.name)
            }

            for index in [0, vector.size / 2, vector.size - 1] {
                var badSig = signature
                badSig[index] ^= 1
                XCTAssertFalse(RSASignature.verify(badSig, digest: Self.digest, modulus: modulus, exponent: vector.exponent), "\(vector.name) sig[\(index)]")
                XCTAssertFalse(RSASignature.verifyPortable(badSig, digest: Self.digest, modulus: modulus, exponent: vector.exponent), "\(vector.name) sig[\(index)]")
            }

            var badDigest = Self.digest
            badDigest[15] ^= 0x80
            XCTAssertFalse(RSASignature.verify(signature, digest: badDigest, modulus: modulus, exponent: vector.exponent), "\(vector.name) digest")
            XCTAssertFalse(RSASignature.verifyPortable(signature, digest: badDigest, modulus: modulus, exponent: vector.exponent), "\(vector.name) digest")

            var badMod = modulus
            badMod[vector.size - 1] ^= 2
            XCTAssertFalse(RSASignature.verify(signature, digest: Self.digest, modulus: badMod, exponent: vector.exponent), "\(vector.name) mod")
            XCTAssertFalse(RSASignature.verifyPortable(signature, digest: Self.digest, modulus: badMod, exponent: vector.exponent), "\(vector.name) mod")

            var badExp = vector.exponent
            badExp[badExp.count - 1] ^= 2
            XCTAssertFalse(RSASignature.verify(signature, digest: Self.digest, modulus: modulus, exponent: badExp), "\(vector.name) exp")
            XCTAssertFalse(RSASignature.verifyPortable(signature, digest: Self.digest, modulus: modulus, exponent: badExp), "\(vector.name) exp")
        }
    }

    func testPortableMatchesSpanOnPublicAndEdgeFixtures() throws {
        let wpRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: CMSFixtures.data("wycheproof-signatures")) as? [String: Any])
        var wpCount = 0
        for group in try XCTUnwrap(wpRoot["groups"] as? [[String: Any]]) where (group["algorithm"] as? String) == "rsa" {
            let key = [UInt8](try XCTUnwrap((group["key"] as? String).flatMap { Data(base64Encoded: $0) }))
            let (modulus, exponent) = try XCTUnwrap(LoomCMSSignature.integers(key))
            for test in try XCTUnwrap(group["tests"] as? [[Any]]) {
                let message = try XCTUnwrap((test[1] as? String).flatMap { Data(base64Encoded: $0) })
                let signature = [UInt8](try XCTUnwrap((test[2] as? String).flatMap { Data(base64Encoded: $0) }))
                let digest = LoomWireSHA256.digest(message)
                let expected = try XCTUnwrap(test[3] as? Bool)
                XCTAssertEqual(RSASignature.verify(signature, digest: digest, modulus: modulus, exponent: exponent), expected, "wp \(test[0])")
                XCTAssertEqual(RSASignature.verifyPortable(signature, digest: digest, modulus: modulus, exponent: exponent), expected, "wp portable \(test[0])")
                wpCount += 1
            }
        }
        XCTAssertEqual(wpCount, 40)

        let edgeRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: CMSFixtures.data("signature-edge-cases")) as? [String: Any])
        let moduli = try XCTUnwrap(edgeRoot["rsa"] as? [[Any]])
        XCTAssertEqual(moduli.count, 8)
        for test in moduli {
            let modulus = [UInt8](try XCTUnwrap((test[1] as? String).flatMap { Data(base64Encoded: $0) }))
            let exponent = [UInt8](try XCTUnwrap((test[2] as? String).flatMap { Data(base64Encoded: $0) }))
            let digest = [UInt8](try XCTUnwrap((test[3] as? String).flatMap { Data(base64Encoded: $0) }))
            let signature = [UInt8](try XCTUnwrap((test[4] as? String).flatMap { Data(base64Encoded: $0) }))
            XCTAssertTrue(RSASignature.verify(signature, digest: digest, modulus: modulus, exponent: exponent), "edge \(test[0])")
            XCTAssertTrue(RSASignature.verifyPortable(signature, digest: digest, modulus: modulus, exponent: exponent), "edge portable \(test[0])")
        }
    }

    func testDegenerateModuliAndSignaturesAreRejected() {
        let shortTopMod = [UInt8](repeating: 0, count: 7) + [1] + [UInt8](repeating: 0x55, count: 127) + [1]
        let zeroTopWordMod = [UInt8](repeating: 0, count: 8) + [0x80] + [UInt8](repeating: 0x55, count: 126) + [1]
        let low128Mod = [0x7f] + [UInt8](repeating: 0xff, count: 127)
        let exp: [UInt8] = [1, 0, 1]

        for mod in [shortTopMod, zeroTopWordMod, low128Mod] {
            let sig = [UInt8](repeating: 0, count: mod.count - 1) + [1]
            XCTAssertEqual(RSASignature.verify(sig, digest: Self.digest, modulus: mod, exponent: exp),
                           referenceVerify(sig, digest: Self.digest, modulus: mod, exponent: exp))
            XCTAssertEqual(RSASignature.verifyPortable(sig, digest: Self.digest, modulus: mod, exponent: exp),
                           referenceVerify(sig, digest: Self.digest, modulus: mod, exponent: exp))
            XCTAssertFalse(RSASignature.verify(sig, digest: Self.digest, modulus: mod, exponent: exp))
            XCTAssertFalse(RSASignature.verifyPortable(sig, digest: Self.digest, modulus: mod, exponent: exp))
        }

        for size in [128, 256, 257, 480, 481, 1024] {
            let mod = [0x80] + [UInt8](repeating: 0x5a, count: size - 2) + [0x5b]
            let zeroSig = [UInt8](repeating: 0, count: size)
            let oneSig = [UInt8](repeating: 0, count: size - 1) + [1]
            var minusOneSig = mod
            minusOneSig[size - 1] &-= 1
            let highSig = [UInt8](repeating: 0xff, count: size)
            for sig in [zeroSig, oneSig, minusOneSig, mod, highSig, [UInt8](repeating: 1, count: size - 1), [UInt8](repeating: 1, count: size + 1)] {
                XCTAssertFalse(RSASignature.verify(sig, digest: Self.digest, modulus: mod, exponent: exp), "size \(size) sigLen \(sig.count)")
                XCTAssertFalse(RSASignature.verifyPortable(sig, digest: Self.digest, modulus: mod, exponent: exp), "size \(size) sigLen \(sig.count)")
            }
            for badDigest in [[], [UInt8](repeating: 1, count: 31), [UInt8](repeating: 1, count: 33)] as [[UInt8]] {
                XCTAssertFalse(RSASignature.verify(oneSig, digest: badDigest, modulus: mod, exponent: exp))
                XCTAssertFalse(RSASignature.verifyPortable(oneSig, digest: badDigest, modulus: mod, exponent: exp))
            }
            for badExp in [[], [0], [1], [2], [0, 1], [1, 0, 2], [UInt8](repeating: 1, count: 9)] as [[UInt8]] {
                XCTAssertFalse(RSASignature.verify(oneSig, digest: Self.digest, modulus: mod, exponent: badExp))
                XCTAssertFalse(RSASignature.verifyPortable(oneSig, digest: Self.digest, modulus: mod, exponent: badExp))
            }
        }
    }

    func testCMSParserStructuralEdgeCases() {
        func der(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
            let n = content.count
            if n < 0x80 { return [tag, UInt8(n)] + content }
            if n < 0x100 { return [tag, 0x81, UInt8(n)] + content }
            return [tag, 0x82, UInt8(n >> 8), UInt8(n & 0xff)] + content
        }
        let sha256Alg = der(0x30, der(0x06, [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01]) + [0x05, 0x00])
        let rsaAlg = der(0x30, der(0x06, [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01]) + [0x05, 0x00])
        let signedDataOID = der(0x06, [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02])
        let plainDataOID = der(0x06, [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01])

        func buildCMS(optionalParts: [[UInt8]], unsigned: [UInt8] = [], extraSignerFields: [UInt8] = []) -> Data {
            let signerInfo = der(0x30, der(0x02, [1]) + der(0x80, [0xaa]) + sha256Alg + rsaAlg + der(0x04, [1, 2, 3, 4]) + unsigned + extraSignerFields)
            let body = der(0x02, [1]) + der(0x31, sha256Alg) + der(0x30, plainDataOID) + optionalParts.flatMap { $0 } + der(0x31, signerInfo)
            return Data(der(0x30, signedDataOID + der(0xa0, der(0x30, body))))
        }

        let certs = der(0xa0, der(0x30, [0x05, 0x00]))
        let crls = der(0xa1, der(0x30, [0x05, 0x00]))
        XCTAssertNotNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [])))
        XCTAssertNotNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [certs])))
        XCTAssertNotNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [crls])))
        XCTAssertNotNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [certs, crls])))
        XCTAssertNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [crls, certs])))
        XCTAssertNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [certs, certs])))
        XCTAssertNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [crls, crls])))
        XCTAssertNotNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [], unsigned: der(0xa1, []))))
        XCTAssertNotNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [], unsigned: der(0xa1, [0x05, 0x00]))))
        XCTAssertNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [], unsigned: der(0xa1, []), extraSignerFields: der(0xa1, []))))

        let items64 = Array(repeating: [UInt8]([0x05, 0x00]), count: 64).flatMap { $0 }
        let items65 = Array(repeating: [UInt8]([0x05, 0x00]), count: 65).flatMap { $0 }
        XCTAssertNotNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [der(0xa0, items64)])))
        XCTAssertNil(LoomCMSSignerExtractor.record(buildCMS(optionalParts: [der(0xa0, items65)])))

        var deep: [UInt8] = [0x05, 0x00]
        for _ in 0..<20 { deep = der(0x30, deep) }
        XCTAssertNil(LoomCMSSignerExtractor.record(Data(deep)))
    }
}
