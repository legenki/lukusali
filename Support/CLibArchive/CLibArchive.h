// Declarations for the read side of the system libarchive (libarchive.tbd ships in the
// iOS and macOS SDKs without headers). Only what Lukusali uses; signatures match libarchive 3.x.
#ifndef CLIBARCHIVE_H
#define CLIBARCHIVE_H

#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>

struct archive;
struct archive_entry;

#define LK_ARCHIVE_EOF    1
#define LK_ARCHIVE_OK     0
#define LK_ARCHIVE_RETRY  (-10)
#define LK_ARCHIVE_WARN   (-20)
#define LK_ARCHIVE_FAILED (-25)
#define LK_ARCHIVE_FATAL  (-30)

#define LK_AE_IFREG 0100000

struct archive *archive_read_new(void);
int archive_read_support_filter_all(struct archive *);
int archive_read_support_format_all(struct archive *);
int archive_read_open_filename(struct archive *, const char *filename, size_t block_size);
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *buffer, size_t length);
int archive_read_data_skip(struct archive *);
int archive_read_free(struct archive *);
const char *archive_error_string(struct archive *);

const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);

#endif
