// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026, Arm Limited or its affiliates.

#ifndef DT_RUN_CONFIG_H
#define DT_RUN_CONFIG_H

/* The EFI Shell application, GRUB, and Linux parse the same file format. */
#define DT_CONFIG_MAX_SIZE (64U * 1024U)
#define DT_CONFIG_KEYS(X) \
  X(SELECTION_ENABLED, "dt_selection_enabled") \
  X(EBBR_SCT, "dt_ebbr_sct") \
  X(CAPSULE_INFO, "dt_capsule_info") \
  X(UEFI_DEBUG, "dt_uefi_debug") \
  X(BSA_UEFI, "dt_bsa_uefi") \
  X(PFDI, "dt_pfdi") \
  X(UEFI_PING, "dt_uefi_ping") \
  X(CAPSULE_UPDATE, "dt_capsule_update") \
  X(NETWORK_BOOT, "dt_network_boot") \
  X(LINUX_DEBUG, "dt_linux_debug") \
  X(EBBR_FWTS, "dt_ebbr_fwts") \
  X(BSA_LINUX, "dt_bsa_linux") \
  X(DRIVER_INFO, "dt_driver_info") \
  X(DTB_ALIGNMENT, "dt_dtb_alignment") \
  X(VALIDATE, "dt_validate") \
  X(PSCI, "dt_psci") \
  X(SPIN_TABLE, "dt_spin_table") \
  X(KSELFTEST, "dt_kselftest") \
  X(ETHTOOL, "dt_ethtool") \
  X(BLOCK_IO, "dt_block_io") \
  X(POST_SCRIPT, "dt_post_script") \
  X(RUNTIME_MAPPING, "dt_runtime_mapping") \
  X(RESERVED_MEMORY, "dt_reserved_memory") \
  X(BBSR_SCT, "dt_bbsr_sct") \
  X(BBSR_FWTS, "dt_bbsr_fwts") \
  X(BBSR_TPM, "dt_bbsr_tpm") \
  X(SCMI, "dt_scmi")

#define DT_KEY_ID(id, text) DT_##id,
enum { DT_CONFIG_KEYS(DT_KEY_ID) DT_KEY_COUNT };
#undef DT_KEY_ID
#define DT_KEY_NAME(id, text) text,
static const char *const dt_config_keys[] = { DT_CONFIG_KEYS(DT_KEY_NAME) };
#undef DT_KEY_NAME
#undef DT_CONFIG_KEYS

typedef struct {
  unsigned char values[DT_KEY_COUNT];
} ACS_DT_CONFIG;

static inline int
dt_config_enabled(const ACS_DT_CONFIG *cfg, unsigned int key)
{
  return (key != DT_SELECTION_ENABLED && !cfg->values[DT_SELECTION_ENABLED])
         || cfg->values[key];
}

static int
dt_space(unsigned char c)
{
  return c == ' ' || c == '\t';
}

static int
dt_key_matches(const unsigned char *start, const unsigned char *end, const char *name)
{
  while (start < end && *name && *start == (unsigned char)*name) {
    ++start;
    ++name;
  }
  return start == end && *name == '\0';
}

/* Accept only "set KEY=0" / "set KEY=1", blank lines and whole-line comments. */
static int
dt_parse_line(const unsigned char *p, const unsigned char *end,
              unsigned char *seen, ACS_DT_CONFIG *cfg)
{
  const unsigned char *key;
  const unsigned char *key_end;
  unsigned int i;

  while (p < end && dt_space(*p))
    ++p;
  if (p == end || *p == '#')
    return 1;
  if (end - p < 4 || p[0] != 's' || p[1] != 'e' || p[2] != 't' || !dt_space(p[3]))
    return 0;
  p += 4;
  while (p < end && dt_space(*p))
    ++p;
  key = p;
  while (p < end && !dt_space(*p) && *p != '=')
    ++p;
  key_end = p;
  while (p < end && dt_space(*p))
    ++p;
  if (p == end || *p++ != '=')
    return 0;
  while (p < end && dt_space(*p))
    ++p;
  while (end > p && dt_space(end[-1]))
    --end;
  if (end - p != 1 || (*p != '0' && *p != '1'))
    return 0;

  for (i = 0; i < DT_KEY_COUNT; ++i) {
    if (dt_key_matches(key, key_end, dt_config_keys[i])) {
      if (seen[i])
        return 0;
      seen[i] = 1;
      cfg->values[i] = (unsigned char)(*p - '0');
      return 1;
    }
  }
  return 0;
}

/*
 * Return zero on success or the offending 1-based line. Convert UTF-16LE text
 * from a host editor in place. No caller needs to terminate the buffer with NUL.
 */
static inline unsigned long
dt_config_parse(unsigned char *bytes, unsigned long size, ACS_DT_CONFIG *cfg)
{
  unsigned char seen[DT_KEY_COUNT] = { 0 };
  unsigned long read_at = 0, written = 0, line_start = 0, line = 1;
  unsigned long stride = 1;
  unsigned int i;

  if (size > DT_CONFIG_MAX_SIZE)
    return 1;
  for (i = 0; i < DT_KEY_COUNT; ++i)
    cfg->values[i] = 0;
  if (size >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe) {
    read_at = 2;
    stride = 2;
    if (size % 2)
      return 1;
  } else if (size >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf) {
    read_at = 3;
  }

  for (; read_at < size; read_at += stride) {
    unsigned char c = bytes[read_at];
    if ((stride == 2 && bytes[read_at + 1]) || c >= 127 ||
        (c < ' ' && c != '\t' && c != '\n' && c != '\r'))
      return line;
    if (c == '\r' && (read_at + stride >= size || bytes[read_at + stride] != '\n'))
      return line;
    if (c == '\n') {
      unsigned long end = written;
      if (end > line_start && bytes[end - 1] == '\r')
        --end;
      if (!dt_parse_line(bytes + line_start, bytes + end, seen, cfg))
        return line;
      line_start = written;
      ++line;
    } else {
      bytes[written++] = c;
    }
  }
  if (written > line_start && !dt_parse_line(bytes + line_start, bytes + written, seen, cfg))
    return line;
  return seen[DT_SELECTION_ENABLED] ? 0 : line;
}
#endif
