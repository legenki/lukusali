/* Hand-written config.h for building DjVuLibre's libdjvu inside Lukusali (Apple platforms, clang). */
#ifndef LK_DJVU_CONFIG_H
#define LK_DJVU_CONFIG_H

#define DJVULIBRE_VERSION "3.5.29-lukusali"
#define AUTOCONF 1
#define UNIX 1

#define HAVE_NAMESPACES 1
#define HAVE_STDINCLUDES 1
#define HAVE_TYPENAME 1
#define HAVE_BOOL 1
#define HAVE_EXCEPTIONS 1
#define HAVE_MEMBER_TEMPLATES 1
#define HAVE_GCCTLS 1
#define HAVE_INTEL_ATOMIC_BUILTINS 1
#define HAVE_PTHREAD 1

#define HAVE_DIRENT_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_STDINT_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STDDEF_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_WCHAR_H 1
#define HAVE_WCTYPE_H 1
#define HAVE_MBSTATE_T 1
#define HAVE_NEW_H 1
#define HAVE_SNPRINTF 1
#define HAVE_VSNPRINTF 1
#define HAVE_STRERROR 1
#define HAVE_GETPWUID 1
#define HAVE_MMAP 1
#define HAVE_UNISTD_H 1
#define HAVE_WCRTOMB 1
#define HAVE_MBRTOWC 1
#define HAVE_MBRLEN 1
#define HAVE_WCSLEN 1
#define HAS_WCHAR 1
#define HAS_WCTYPE 1
#define HAS_MBSTATE 1

/* No IJG libjpeg: the rare JPEG-encoded DjVu chunks are not decoded. */
#undef HAVE_JPEG
#undef HAVE_TIFF

#define DIR_DATADIR "/usr/share"

#endif
