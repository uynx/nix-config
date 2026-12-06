{
  fetchurl,
  runCommand,
  unzip,
  jq,
}:
let
  # The key keeps each extension's store ID, which the profile's logins and settings are filed under.
  unpack =
    {
      id,
      version,
      key,
      src,
    }:
    {
      inherit id version;
      dir =
        runCommand "${id}-${version}"
          {
            nativeBuildInputs = [
              unzip
              jq
            ];
          }
          ''
            unzip -q ${src} -d src || [ $? -eq 1 ]
            [ "$(printf %s '${key}' | base64 -d | sha256sum | head -c32 | tr 0-9a-f a-p)" = ${id} ]
            jq --arg key '${key}' '.key = $key' src/manifest.json > manifest.json
            mv manifest.json src/manifest.json
            mv src $out
          '';
    };
in
{
  extensions = map unpack [
    {
      id = "fkgkibajhfbepljeaefdnfnegdcjomkh";
      version = "1.77.4";
      key = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAsgdkJHEX8xHAytYy3Rihqn5FoU/cbPKhoorkCCsgF8HR2y2OSWGM1Ojrmnr0ebgM9WA1pl1hr1CmOH7DjgQVKRhzBjK7/Zb6RVJNPVGEQvV9CdCUwOTKsu1qQGRbjm9Z/DkYxgu6B2sLo0ZpQ/IBsmBvs+FGR4CqrWra8GZPwn7n3FibeoxcArWiAx85N2Oyiaef2Geytoog4hS+I5Fs3ymKkEeTYM3tzeC0U5nZ010LCnlQe0cQ3UDOro8VzLosuhaxAsrPFErIOfIUfvV3sNhQJrySqgii9Xv6RWT8TI3pHL1yjevKKTxNb2VbPlTOi5MyzPowWV8hHJEOkwq2dQIDAQAB";
      src = fetchurl {
        url = "https://github.com/gorhill/uBlock/releases/download/1.77.4/uBlock0_1.77.4.chromium.crx";
        hash = "sha256-phk1s9Q7tsrmc6rbHz7SWia23Porh117L8l9ja/iyAc=";
      };
    }
    {
      id = "ocaahdebbfolfmndjeplogmgcagdmblk";
      version = "1.5.5.4";
      key = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqF/d41Q7agjkUzYq8ZGbQr8XW8mmEIMXOnR1uCTnYLL+Dm9Z+LO50xZukOISNy6zFxpI8ts/OGLsm+I2x9+UprUU4/EVdmxuwegFE6NBoEhHoRNYY0gbXZkaU8YY/XwzjVY/k18DDhl5NYPEnF6uq4Oyidg+xtd3W4+iGYczuOLER1Tp5y614zOTphcvFYhvUkCijQ6HT1TtRq/34SlFoRQqo4SFiLriK451xWIcfwiMLIekWrdoQa1v8dqIlMA3r6CKc0QykJpSYbiyormWiZ0hl2HLpkZ85mD9V0eDQ5RCtb6vkybK7INcq4yKQV4YkXhr9NpX9U4re4dlFQjEJQIDAQAB";
      src = fetchurl {
        url = "https://github.com/NeverDecaf/chromium-web-store/releases/download/v1.5.5.4/Chromium.Web.Store.crx";
        hash = "sha256-Y8B1tKJbEa8sU22tGRlG6NlUf5LVtsJXss5BONKZbzI=";
      };
    }
    {
      id = "bkdgflcldnnnapblkhphbgpggdiikppg";
      version = "2026.12.4";
      key = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAiBT87n10DJThnyCP1tDHZV9PB9o6oXu5yhP9G1M+6Jg7aZTCUfE6nx6i3Fpr3UU7IEHFZNJBGmVTtluXE/zgHKbE8/+RWp/NWIa29xDtdiT9QNbamzINAwrw4qRflxz+XrvTrFnBmo9RrzzQp748sX86QeOdEIwfPC0jygEKSLkatUx0lTkQRaOa9Iv4ryE7ze0CbogvE2vWiIOjlBNNz7i2TBV4L0OfUYLAqHMmiZi0Ekv7OJzoJNvSJpGet9+RBUptVzWkKCE9iJPB9kiWV39Sm9LvXJ2/tUKMOuCEY7bcy+KttrrbY8y/rj/SdUJnnQVYVesLrV3WxWhq/EmTCwIDAQAB";
      src = fetchurl {
        url = "https://github.com/duckduckgo/duckduckgo-privacy-extension/releases/download/2026.12.4/chrome-release-20261204_101606.zip";
        hash = "sha256-ysIlzm0fiffkOqSf19RtGSscbXffpNS6pcNwLjqGZfY=";
      };
    }
  ];
  dictionary = runCommand "en-US-10-2.bdic" { } ''
    base64 -d ${
      fetchurl {
        name = "en-US-10-2.bdic.b64";
        url = "https://chromium.googlesource.com/chromium/deps/hunspell_dictionaries/+/00f6e69c905b30fdf701cdcef6a517582d7e0028/en-US-10-2.bdic?format=TEXT";
        hash = "sha256-8dFvMN1lIXe7nvx9o31/ZyR7RNUFYufZrNPm8ebfXvI=";
      }
    } > $out
    test -s $out
  '';
}
