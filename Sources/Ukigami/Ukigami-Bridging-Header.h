//  Ukigami-Bridging-Header.h
//  同梱 PCRE2（UTF-16版）を Swift へ公開する。詳細は Vendor/pcre2/README-VENDORING.md
#ifndef PCRE2_STATIC
#define PCRE2_STATIC
#endif
#ifndef PCRE2_CODE_UNIT_WIDTH
#define PCRE2_CODE_UNIT_WIDTH 16
#endif
#include "Vendor/pcre2/pcre2.h"
