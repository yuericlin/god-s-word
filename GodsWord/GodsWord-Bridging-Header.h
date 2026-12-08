//
//  GodsWord-Bridging-Header.h
//  Declarations for the C code compiled into the app:
//  spellfix1, SQLite's public-domain spelling-correction
//  extension (Vendor/spellfix.c), which the search index
//  registers on its connections to build and query its
//  vocabulary table (REQ-SE-6).
//

#ifndef GodsWord_Bridging_Header_h
#define GodsWord_Bridging_Header_h

#include <sqlite3.h>

typedef struct sqlite3_api_routines sqlite3_api_routines;
int sqlite3_spellfix_init(sqlite3 *db, char **pzErrMsg,
                          const sqlite3_api_routines *pApi);

#endif /* GodsWord_Bridging_Header_h */
