// SPDX-License-Identifier: Apache-2.0
/*
 * Instantiate the verified lp_runtime.ko carrier with a new compiled module
 * name and, optionally, a deterministic NOP prefix in the replacement
 * function's text section. This avoids an in-guest compiler while letting
 * each fused livepatch carrier have its real klp/module identity.
 */
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define SECTION_NAME ".gnu.linkonce.this_module"
#define SPACER_NAME ".evasive_spacer"
#define TEMPLATE_NAME "lp_runtime"
#define SPACER_TEMPLATE_NAME "spacer_template"
#define TARGET_NAME "evasive_lp_runtime_cmdline_show"
#define MAX_IMAGE_SIZE (64U * 1024U * 1024U)
#define MAX_TEXT_PAD 65536U

#define SHT_SYMTAB 2U
#define SHT_STRTAB 3U
#define SHT_RELA 4U
#define SHT_NOBITS 8U
#define SHT_REL 9U
#define SHF_EXECINSTR 4U
#define SHN_UNDEF 0U
#define SHN_XINDEX 0xffffU
#define STT_FUNC 2U
#define ET_REL 1U
#define EM_X86_64 62U

struct image {
	unsigned char *data;
	size_t size;
	uint64_t shoff;
	uint16_t shentsize;
	uint16_t shnum;
	uint16_t shstrndx;
};

struct plan {
	uint16_t text;
	uint16_t symtab;
	uint32_t function_symbol;
	uint16_t spacer;
	uint64_t insertion;
	uint64_t old_function;
	uint64_t pad;
	uint64_t insert_pad;
	int has_spacer;
};

static int fail(const char *format, ...)
{
	va_list args;

	fprintf(stderr, "instantiate-lp: ");
	va_start(args, format);
	vfprintf(stderr, format, args);
	va_end(args);
	fputc('\n', stderr);
	return 1;
}

static uint16_t u16(const unsigned char *p)
{
	return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t u32(const unsigned char *p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
	       ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint64_t u64(const unsigned char *p)
{
	return (uint64_t)u32(p) | ((uint64_t)u32(p + 4) << 32);
}

static void put32(unsigned char *p, uint32_t value)
{
	p[0] = (unsigned char)value;
	p[1] = (unsigned char)(value >> 8);
	p[2] = (unsigned char)(value >> 16);
	p[3] = (unsigned char)(value >> 24);
}

static void put64(unsigned char *p, uint64_t value)
{
	put32(p, (uint32_t)value);
	put32(p + 4, (uint32_t)(value >> 32));
}

static int in_range(uint64_t offset, uint64_t length, size_t size)
{
	return offset <= (uint64_t)size && length <= (uint64_t)size - offset;
}

static unsigned char *header(const struct image *image, uint16_t index)
{
	return image->data + (size_t)(image->shoff +
				     (uint64_t)index * image->shentsize);
}

static const char *section_name(const struct image *image, uint16_t index)
{
	const unsigned char *strings_header = header(image, image->shstrndx);
	uint64_t offset = u64(strings_header + 24);

	return (const char *)image->data + (size_t)offset +
	       u32(header(image, index));
}

static int parse_image(struct image *image, int require_module_elf)
{
	uint64_t entry_size, count, strings_index, strings_offset, strings_size;
	const unsigned char *names;
	uint16_t i;

	if (image->size < 64 || memcmp(image->data, "\177ELF\2\1\1", 7))
		return fail("expected little-endian ELF64");
	if (require_module_elf &&
	    (u16(image->data + 16) != ET_REL || u16(image->data + 18) != EM_X86_64))
		return fail("padding requires an x86-64 relocatable module");

	image->shoff = u64(image->data + 40);
	entry_size = u16(image->data + 58);
	count = u16(image->data + 60);
	strings_index = u16(image->data + 62);
	if (entry_size < 64 || count == 0 || strings_index >= count ||
	    !in_range(image->shoff, entry_size * count, image->size))
		return fail("malformed section table");
	image->shentsize = (uint16_t)entry_size;
	image->shnum = (uint16_t)count;
	image->shstrndx = (uint16_t)strings_index;

	strings_offset = u64(header(image, image->shstrndx) + 24);
	strings_size = u64(header(image, image->shstrndx) + 32);
	if (u32(header(image, image->shstrndx) + 4) != SHT_STRTAB ||
	    !in_range(strings_offset, strings_size, image->size))
		return fail("malformed section names");
	names = image->data + (size_t)strings_offset;

	for (i = 0; i < image->shnum; i++) {
		const unsigned char *section = header(image, i);
		uint32_t name_index = u32(section);
		uint32_t type = u32(section + 4);
		uint64_t offset = u64(section + 24);
		uint64_t size = u64(section + 32);

		if (name_index >= strings_size ||
		    !memchr(names + name_index, '\0',
			    (size_t)(strings_size - name_index)))
			return fail("unterminated or out-of-range section name");
		if (type != SHT_NOBITS && !in_range(offset, size, image->size))
			return fail("section %s is outside the image", section_name(image, i));
	}
	return 0;
}

static int read_image(const char *path, unsigned char **data, size_t *size)
{
	FILE *file = fopen(path, "rb");
	long length;

	if (!file)
		return fail("open %s: %s", path, strerror(errno));
	if (fseek(file, 0, SEEK_END) || (length = ftell(file)) < 0 ||
	    fseek(file, 0, SEEK_SET)) {
		fclose(file);
		return fail("size %s failed", path);
	}
	if ((unsigned long)length > MAX_IMAGE_SIZE) {
		fclose(file);
		return fail("unreasonable image size");
	}
	*data = malloc((size_t)length ? (size_t)length : 1U);
	if (!*data) {
		fclose(file);
		return fail("out of memory");
	}
	*size = (size_t)length;
	if (*size && fread(*data, 1, *size, file) != *size) {
		fclose(file);
		free(*data);
		return fail("short read on %s", path);
	}
	if (fclose(file)) {
		free(*data);
		return fail("close %s failed", path);
	}
	return 0;
}

static int write_image(const char *path, const unsigned char *data, size_t size)
{
	static const char suffix[] = ".tmp.XXXXXX";
	char *temporary;
	FILE *file = NULL;
	int fd, failed = 0, saved_errno = 0;
	size_t path_length = strlen(path);

	if (path_length > SIZE_MAX - sizeof(suffix))
		return fail("output path is too long");
	temporary = malloc(path_length + sizeof(suffix));
	if (!temporary)
		return fail("out of memory");
	memcpy(temporary, path, path_length);
	memcpy(temporary + path_length, suffix, sizeof(suffix));
	fd = mkstemp(temporary);
	if (fd < 0) {
		saved_errno = errno;
		free(temporary);
		return fail("create output beside %s: %s", path,
			    strerror(saved_errno));
	}
	file = fdopen(fd, "wb");
	if (!file) {
		saved_errno = errno;
		close(fd);
		unlink(temporary);
		free(temporary);
		return fail("open temporary output: %s", strerror(saved_errno));
	}
	if (fchmod(fd, 0644))
		failed = 1;
	if (!failed && size && fwrite(data, 1, size, file) != size)
		failed = 1;
	if (fclose(file))
		failed = 1;
	if (!failed && rename(temporary, path))
		failed = 1;
	if (failed) {
		saved_errno = errno;
		unlink(temporary);
		free(temporary);
		return fail("incomplete write on %s: %s", path,
			    strerror(saved_errno ? saved_errno : EIO));
	}
	free(temporary);
	return 0;
}

static size_t identity_matches(const struct image *image, uint16_t index,
			       const char *name, size_t length,
			       uint64_t *match_offset)
{
	const unsigned char *section = header(image, index);
	uint64_t start = u64(section + 24), section_size = u64(section + 32);
	uint64_t i;
	size_t matches = 0;

	if (section_size < length + 1)
		return 0;
	for (i = 0; i + length < section_size; i++) {
		if (!memcmp(image->data + (size_t)(start + i), name, length + 1)) {
			matches++;
			if (match_offset)
				*match_offset = start + i;
		}
	}
	return matches;
}

static int find_identity(const struct image *image, uint16_t *module_section,
			 uint64_t *name_offset, const char *template_name)
{
	size_t i, matches = 0;
	const size_t old_length = strlen(template_name);

	for (i = 0; i < image->shnum; i++) {
		uint64_t found = 0;
		size_t section_matches;

		if (strcmp(section_name(image, (uint16_t)i), SECTION_NAME))
			continue;
		if (u32(header(image, (uint16_t)i) + 4) == SHT_NOBITS)
			return fail("%s cannot be NOBITS", SECTION_NAME);
		section_matches = identity_matches(image, (uint16_t)i, template_name,
						  old_length, &found);
		if (section_matches) {
			if (*module_section != UINT16_MAX)
				return fail("multiple module identity sections contain %s",
					    template_name);
			*module_section = (uint16_t)i;
			*name_offset = found;
			matches = section_matches;
		}
	}
	if (*module_section == UINT16_MAX)
		return fail("required section not found");
	if (matches != 1)
		return fail("expected one template identity in %s, found %zu",
			    SECTION_NAME, matches);
	return 0;
}

static int verify_identity(const struct image *image, const char *new_name,
			   const char *template_name)
{
	uint64_t ignored = 0;
	size_t matches = 0, old_matches = 0;
	uint16_t i;
	int found_section = 0;

	for (i = 0; i < image->shnum; i++) {
		if (strcmp(section_name(image, i), SECTION_NAME))
			continue;
		found_section = 1;
		matches += identity_matches(image, i, new_name, strlen(new_name), NULL);
		old_matches += identity_matches(image, i, template_name,
					      strlen(template_name), &ignored);
	}
	if (!found_section || matches != 1)
		return fail("new module identity is not unique");
	if (strcmp(new_name, template_name) && old_matches)
		return fail("output retained the old module identity");
	return 0;
}

static int string_table(const struct image *image, uint32_t index,
			uint64_t *offset, uint64_t *size)
{
	const unsigned char *section;

	if (index >= image->shnum)
		return fail("string table index is out of range");
	section = header(image, (uint16_t)index);
	if (u32(section + 4) != SHT_STRTAB)
		return fail("section %s is not a string table", section_name(image, index));
	*offset = u64(section + 24);
	*size = u64(section + 32);
	return 0;
}

static int validate_symtab(const struct image *image, uint16_t index)
{
	const unsigned char *section = header(image, index);
	uint64_t strings_offset, strings_size, symbol_count;
	uint64_t entry_size = u64(section + 56), size = u64(section + 32);
	uint64_t i;

	if (entry_size < 24 || size % entry_size)
		return fail("malformed symbol table %s", section_name(image, index));
	if (string_table(image, u32(section + 40), &strings_offset,
			 &strings_size))
		return 1;
	symbol_count = size / entry_size;
	if (u32(section + 44) > symbol_count)
		return fail("invalid local symbol boundary in %s", section_name(image, index));
	for (i = 0; i < symbol_count; i++) {
		const unsigned char *symbol = image->data +
			(size_t)(u64(section + 24) + i * entry_size);
		uint32_t name = u32(symbol);
		uint16_t section_index = u16(symbol + 6);

		if (name >= strings_size ||
		    !memchr(image->data + (size_t)strings_offset + name, '\0',
			    (size_t)(strings_size - name)))
			return fail("unterminated or out-of-range symbol name");
		if (section_index == SHN_XINDEX)
			return fail("extended symbol section indexes are unsupported");
		if (section_index < image->shnum) {
			const unsigned char *target = header(image, section_index);
			uint64_t value = u64(symbol + 8), symbol_size = u64(symbol + 16);
			uint64_t target_size = u64(target + 32);

			if (value > target_size || symbol_size > target_size - value)
				return fail("symbol %u in %s exceeds its section",
					    (unsigned int)i, section_name(image, index));
		}
	}
	return 0;
}

static size_t relocation_width(uint32_t type)
{
	switch (type) {
	case 0: /* R_X86_64_NONE */
		return 0;
	case 14: /* R_X86_64_8 */
	case 15: /* R_X86_64_PC8 */
		return 1;
	case 12: /* R_X86_64_16 */
	case 13: /* R_X86_64_PC16 */
		return 2;
	case 1: /* R_X86_64_64 */
	case 8: /* R_X86_64_RELATIVE */
	case 24: /* R_X86_64_PC64 */
	case 25: /* R_X86_64_GOTOFF64 */
	case 33: /* R_X86_64_SIZE64 */
		return 8;
	case 2: /* R_X86_64_PC32 */
	case 3: /* R_X86_64_GOT32 */
	case 4: /* R_X86_64_PLT32 */
	case 9: /* R_X86_64_GOTPCREL */
	case 10: /* R_X86_64_32 */
	case 11: /* R_X86_64_32S */
	case 26: /* R_X86_64_GOTPC32 */
	case 32: /* R_X86_64_SIZE32 */
	case 41: /* R_X86_64_GOTPCRELX */
	case 42: /* R_X86_64_REX_GOTPCRELX */
		return 4;
	default:
		return SIZE_MAX;
	}
}

static int validate_rela(const struct image *image, uint16_t index)
{
	const unsigned char *section = header(image, index);
	const unsigned char *target, *symbols;
	uint64_t size = u64(section + 32), entry_size = u64(section + 56);
	uint64_t symbol_size, symbol_entry_size, i;
	uint16_t target_index = (uint16_t)u32(section + 44);
	uint16_t symbol_index = u32(section + 40);

	if (u32(section + 40) >= image->shnum || u32(section + 44) >= image->shnum)
		return fail("relocation table link is out of range");
	target = header(image, target_index);
	if (u32(header(image, symbol_index) + 4) != SHT_SYMTAB)
		return fail("relocation table %s is not linked to a symtab",
			    section_name(image, index));
	symbols = header(image, symbol_index);
	symbol_size = u64(symbols + 32);
	symbol_entry_size = u64(symbols + 56);
	if (symbol_entry_size < 24 || symbol_size % symbol_entry_size)
		return fail("malformed linked symbol table");
	if (entry_size < 24 || size % entry_size)
		return fail("malformed relocation table %s", section_name(image, index));

	for (i = 0; i < size / entry_size; i++) {
		const unsigned char *rela = image->data +
			(size_t)(u64(section + 24) + i * entry_size);
		uint64_t info = u64(rela + 8), offset = u64(rela);
		uint32_t type = (uint32_t)info, symbol = (uint32_t)(info >> 32);
		uint64_t width = relocation_width(type);

		if (width == SIZE_MAX)
			return fail("unsupported x86-64 relocation type %u", type);
		if (symbol >= symbol_size / symbol_entry_size)
			return fail("relocation symbol index is out of range");
		if (offset > u64(target + 32) || width > u64(target + 32) - offset)
			return fail("relocation r_offset exceeds section %s",
				    section_name(image, target_index));
	}
	return 0;
}

static int analyze_image(struct image *image, uint64_t pad,
			 const char *template_name, struct plan *plan)
{
	uint16_t i;
	size_t matches = 0;
	int spacer_only = !strcmp(template_name, SPACER_TEMPLATE_NAME);

	memset(plan, 0, sizeof(*plan));
	plan->text = UINT16_MAX;
	plan->spacer = UINT16_MAX;
	plan->pad = pad;
	for (i = 0; i < image->shnum; i++) {
		const unsigned char *section = header(image, i);
		uint32_t type = u32(section + 4);

		if (type == SHT_SYMTAB && validate_symtab(image, i))
			return 1;
		if (type == SHT_REL)
			return fail("REL relocations are unsupported; x86-64 modules require RELA");
		if (type == SHT_RELA && validate_rela(image, i))
			return 1;
		if (!strcmp(section_name(image, i), SPACER_NAME)) {
			if (plan->has_spacer || type != SHT_NOBITS)
				return fail("expected one NOBITS %s section", SPACER_NAME);
			plan->spacer = i;
			plan->has_spacer = 1;
			if (UINT64_MAX - u64(section + 32) < pad)
				return fail("%s size overflows", SPACER_NAME);
		}
	}
	if (spacer_only) {
		if (!plan->has_spacer)
			return fail("%s requires one NOBITS %s section",
				    SPACER_TEMPLATE_NAME, SPACER_NAME);
		return 0;
	}

	for (i = 0; i < image->shnum; i++) {
		const unsigned char *section = header(image, i);
		uint64_t strings_offset, strings_size, entry_size, j;

		if (u32(section + 4) != SHT_SYMTAB)
			continue;
		string_table(image, u32(section + 40), &strings_offset,
			     &strings_size);
		entry_size = u64(section + 56);
		for (j = 0; j < u64(section + 32) / entry_size; j++) {
			const unsigned char *symbol = image->data +
				(size_t)(u64(section + 24) + j * entry_size);
			uint16_t symbol_section = u16(symbol + 6);
			const char *name = (const char *)image->data +
				(size_t)strings_offset + u32(symbol);

			if (symbol_section >= image->shnum || strcmp(name, TARGET_NAME))
				continue;
			if ((symbol[4] & 0xfU) != STT_FUNC)
				return fail("%s is not STT_FUNC", TARGET_NAME);
			plan->text = symbol_section;
			plan->symtab = i;
			plan->function_symbol = (uint32_t)j;
			plan->old_function = u64(symbol + 8);
			matches++;
		}
	}
	if (matches != 1)
		return fail("expected one defined %s symbol, found %zu", TARGET_NAME,
			    matches);
	if (u32(header(image, plan->text) + 4) != 1U ||
	    !(u64(header(image, plan->text) + 8) & SHF_EXECINSTR))
		return fail("%s must be defined in executable PROGBITS text", TARGET_NAME);
	plan->insertion = u64(header(image, plan->text) + 24);
	plan->insert_pad = pad;
	if (plan->insertion < 64 ||
	    (image->shoff < plan->insertion &&
	     plan->insertion < image->shoff + (uint64_t)image->shentsize * image->shnum))
		return fail("text insertion overlaps an ELF header");

	for (i = 0; i < image->shnum; i++) {
		const unsigned char *section = header(image, i);
		uint64_t start = u64(section + 24), size = u64(section + 32);

		if (i != plan->text && start >= plan->insertion &&
		    UINT64_MAX - start < plan->insert_pad)
			return fail("file offset adjustment overflows for section %s",
				    section_name(image, i));
		if (i != plan->text && u32(section + 4) != SHT_NOBITS &&
		    start < plan->insertion && plan->insertion < start + size)
			return fail("text insertion crosses section %s", section_name(image, i));
	}
	return 0;
}

static uint64_t moved_file_offset(uint64_t offset, const struct plan *plan)
{
	return offset >= plan->insertion ? offset + plan->insert_pad : offset;
}

static void expected_section_header(const struct image *before, uint16_t index,
				    const struct plan *plan, unsigned char expected[64])
{
	const unsigned char *section = header(before, index);
	uint64_t offset = u64(section + 24), size = u64(section + 32);

	memcpy(expected, section, 64);
	if (index != plan->text)
		offset = moved_file_offset(offset, plan);
	else
		size += plan->insert_pad;
	if (plan->has_spacer && index == plan->spacer)
		size += plan->pad;
	put64(expected + 24, offset);
	put64(expected + 32, size);
}

static uint64_t hash_word(uint64_t hash, uint64_t word)
{
	unsigned int i;

	for (i = 0; i < 8; i++) {
		hash ^= (word >> (i * 8)) & 0xffU;
		hash *= UINT64_C(1099511628211);
	}
	return hash;
}

static int verify_relocations(const struct image *before, const struct image *after,
			      const struct plan *plan)
{
	uint16_t i;
	uint64_t expected_checksum = UINT64_C(1469598103934665603);
	uint64_t actual_checksum = expected_checksum;

	for (i = 0; i < before->shnum; i++) {
		const unsigned char *old_section = header(before, i);
		uint64_t entry_size, count, j;

		if (u32(old_section + 4) != SHT_RELA)
			continue;
		entry_size = u64(old_section + 56);
		count = u64(old_section + 32) / entry_size;
		for (j = 0; j < count; j++) {
			const unsigned char *old_rela = before->data +
				(size_t)(u64(old_section + 24) + j * entry_size);
			const unsigned char *new_rela = after->data +
				(size_t)(moved_file_offset(u64(old_section + 24), plan) +
					 j * entry_size);
			unsigned char expected[24];
			uint16_t source = (uint16_t)u32(old_section + 44);
			uint64_t offset = u64(old_rela);

			memcpy(expected, old_rela, 24);
			if (source == plan->text)
				offset += plan->insert_pad;
			put64(expected, offset);
			/*
			 * Absolute targets consume the rewritten st_value directly.
			 * A PC-relative relocation computes S + A - P. Moving S by
			 * dt and its r_offset (P) by ds already changes the result by
			 * dt - ds, so A must stay unchanged. Adding dt - ds to A as
			 * well would apply the section movements twice. In particular,
			 * intra-text calls retain A, and references across text/non-text
			 * boundaries acquire the necessary +/- pad displacement through
			 * their rewritten symbol value and relocation location.
			 */
			if (memcmp(expected, new_rela, 24))
				return fail("internal relocation verification failed");
			expected_checksum = hash_word(expected_checksum, offset);
			expected_checksum = hash_word(expected_checksum, u64(expected + 8));
			expected_checksum = hash_word(expected_checksum, u64(expected + 16));
			actual_checksum = hash_word(actual_checksum, u64(new_rela));
			actual_checksum = hash_word(actual_checksum, u64(new_rela + 8));
			actual_checksum = hash_word(actual_checksum, u64(new_rela + 16));
		}
	}
	if (expected_checksum != actual_checksum)
		return fail("relocation adjustment checksum mismatch");
	return 0;
}

static int verify_symbols(const struct image *before, const struct image *after,
			  const struct plan *plan)
{
	uint16_t i;

	for (i = 0; i < before->shnum; i++) {
		const unsigned char *old_section = header(before, i);
		uint64_t entry_size, count, j;

		if (u32(old_section + 4) != SHT_SYMTAB)
			continue;
		entry_size = u64(old_section + 56);
		count = u64(old_section + 32) / entry_size;
		for (j = 0; j < count; j++) {
			const unsigned char *old_symbol = before->data +
				(size_t)(u64(old_section + 24) + j * entry_size);
			const unsigned char *new_symbol = after->data +
				(size_t)(moved_file_offset(u64(old_section + 24), plan) +
					 j * entry_size);
			unsigned char expected[24];

			memcpy(expected, old_symbol, 24);
			if (u16(old_symbol + 6) == plan->text)
				put64(expected + 8, u64(old_symbol + 8) + plan->insert_pad);
			if (memcmp(expected, new_symbol, 24))
				return fail("internal symbol verification failed");
		}
	}
	return 0;
}

static int verify_output(struct image *before, struct image *after,
			 const struct plan *plan, const char *new_name,
			 const char *template_name)
{
	const unsigned char *old_text = NULL, *new_text;
	uint64_t old_text_offset = 0, new_text_offset = 0, old_text_size = 0;
	struct plan after_plan;
	unsigned char elf_header[64];
	uint64_t i;
	uint16_t section_index;

	if (parse_image(after, 1) ||
	    analyze_image(after, plan->pad, template_name, &after_plan))
		return fail("output ELF did not pass reparse validation");
	if (after->size != before->size + plan->insert_pad ||
	    after_plan.text != plan->text ||
	    after_plan.old_function != plan->old_function + plan->insert_pad)
		return fail("function placement verification failed");
	if (after->shoff != moved_file_offset(before->shoff, plan))
		return fail("output section table offset verification failed");
	memcpy(elf_header, before->data, 64);
	put64(elf_header + 40, after->shoff);
	if (memcmp(elf_header, after->data, 64))
		return fail("unexpected ELF header change");
	for (section_index = 0; section_index < before->shnum; section_index++) {
		unsigned char expected[64];

		expected_section_header(before, section_index, plan, expected);
		if (memcmp(expected, header(after, section_index), 64))
			return fail("section header verification failed for %s",
				    section_name(before, section_index));
	}
	if (verify_symbols(before, after, plan) ||
	    verify_relocations(before, after, plan))
		return 1;
	if (plan->text != UINT16_MAX) {
		old_text = header(before, plan->text);
		new_text = header(after, plan->text);
		old_text_offset = u64(old_text + 24);
		new_text_offset = u64(new_text + 24);
		old_text_size = u64(old_text + 32);
		if (new_text_offset != old_text_offset)
			return fail("text offset verification failed (%llu != %llu)",
				    (unsigned long long)new_text_offset,
				    (unsigned long long)old_text_offset);
		for (i = 0; i < plan->insert_pad; i++) {
			if (after->data[(size_t)new_text_offset + i] != 0x90)
				return fail("NOP prefix verification failed");
		}
		if (memcmp(after->data + (size_t)(new_text_offset + plan->insert_pad),
			   before->data + (size_t)old_text_offset, (size_t)old_text_size))
			return fail("text body verification failed");
	}
	return verify_identity(after, new_name, template_name);
}

static int transform(struct image *before, struct image *after,
		     const struct plan *plan, uint64_t name_offset,
		     const char *new_name, const char *template_name)
{
	uint16_t i;
	size_t old_length = strlen(template_name), new_length = strlen(new_name);

	after->size = before->size + (size_t)plan->insert_pad;
	after->data = malloc(after->size ? after->size : 1U);
	if (!after->data)
		return fail("out of memory");
	memcpy(after->data, before->data, (size_t)plan->insertion);
	memset(after->data + (size_t)plan->insertion, 0x90, (size_t)plan->insert_pad);
	memcpy(after->data + (size_t)(plan->insertion + plan->insert_pad),
	       before->data + (size_t)plan->insertion,
	       before->size - (size_t)plan->insertion);
	after->shoff = before->shoff;
	after->shentsize = before->shentsize;
	after->shnum = before->shnum;
	after->shstrndx = before->shstrndx;
	put64(after->data + 40, moved_file_offset(before->shoff, plan));
	for (i = 0; i < before->shnum; i++) {
		unsigned char expected[64];
		unsigned char *destination = after->data +
			(size_t)(moved_file_offset(before->shoff, plan) +
				 (uint64_t)i * before->shentsize);

		expected_section_header(before, i, plan, expected);
		memcpy(destination, expected, 64);
	}
	for (i = 0; i < before->shnum; i++) {
		const unsigned char *section = header(before, i);
		uint64_t entry_size, count, j;

		if (u32(section + 4) == SHT_SYMTAB) {
			entry_size = u64(section + 56);
			count = u64(section + 32) / entry_size;
			for (j = 0; j < count; j++) {
				const unsigned char *symbol = before->data +
					(size_t)(u64(section + 24) + j * entry_size);
				unsigned char *output_symbol = after->data +
					(size_t)(moved_file_offset(u64(section + 24), plan) +
						 j * entry_size);

				if (u16(symbol + 6) == plan->text)
					put64(output_symbol + 8,
					      u64(symbol + 8) + plan->insert_pad);
			}
		} else if (u32(section + 4) == SHT_RELA) {
			entry_size = u64(section + 56);
			count = u64(section + 32) / entry_size;
			for (j = 0; j < count; j++) {
				unsigned char *output_rela = after->data +
					(size_t)(moved_file_offset(u64(section + 24), plan) +
						 j * entry_size);

				if ((uint16_t)u32(section + 44) == plan->text)
					put64(output_rela,
					      u64(output_rela) + plan->insert_pad);
			}
		}
	}
	name_offset = moved_file_offset(name_offset, plan);
	memset(after->data + (size_t)name_offset, 0, old_length + 1);
	memcpy(after->data + (size_t)name_offset, new_name, new_length);
	return 0;
}

static int parse_pad(const char *value, uint64_t *pad)
{
	const char *p;
	char *end;
	unsigned long parsed;

	if (!*value)
		return 1;
	for (p = value; *p; p++) {
		if (*p < '0' || *p > '9')
			return 1;
	}
	errno = 0;
	parsed = strtoul(value, &end, 10);
	if (errno || *end || parsed > MAX_TEXT_PAD || parsed % 16)
		return 1;
	*pad = parsed;
	return 0;
}

int main(int argc, char **argv)
{
	struct image before = { 0 }, after = { 0 };
	struct plan plan;
	const char *input, *output, *new_name;
	const char *template_name = TEMPLATE_NAME;
	const char *positional[3] = { NULL, NULL, NULL };
	uint16_t module = UINT16_MAX;
	uint64_t name_offset = 0, pad = 0;
	size_t new_length, old_length;
	int arg, positional_count = 0, saw_pad = 0, saw_template = 0;
	int spacer_only, invalid_usage = 0, ret = 1;

	for (arg = 1; arg < argc; arg++) {
		if (!strcmp(argv[arg], "--text-pad-bytes")) {
			if (saw_pad || ++arg >= argc || parse_pad(argv[arg], &pad)) {
				invalid_usage = 1;
				break;
			}
			saw_pad = 1;
		} else if (!strcmp(argv[arg], "--template-name")) {
			if (saw_template || ++arg >= argc) {
				invalid_usage = 1;
				break;
			}
			template_name = argv[arg];
			saw_template = 1;
		} else {
			if (!strncmp(argv[arg], "--", 2) || positional_count == 3) {
				invalid_usage = 1;
				break;
			}
			positional[positional_count++] = argv[arg];
		}
	}
	if (invalid_usage || positional_count != 3 ||
	    (strcmp(template_name, TEMPLATE_NAME) &&
	     strcmp(template_name, SPACER_TEMPLATE_NAME))) {
		fprintf(stderr,
			"usage: instantiate-lp [--template-name lp_runtime|spacer_template]\n"
			"                    [--text-pad-bytes N] TEMPLATE.ko OUTPUT.ko NAME\n"
			"       N must be 0..65536 in 16-byte steps\n");
		return 2;
	}
	input = positional[0];
	output = positional[1];
	new_name = positional[2];
	spacer_only = !strcmp(template_name, SPACER_TEMPLATE_NAME);
	old_length = strlen(template_name);
	new_length = strlen(new_name);
	if (!new_length || new_length > old_length || new_name[0] == '/' ||
	    strchr(new_name, ' ')) {
		fprintf(stderr, "instantiate-lp: invalid or overlong module name\n");
		return 2;
	}
	if (read_image(input, &before.data, &before.size))
		return 1;
	if (parse_image(&before, pad != 0 || spacer_only) ||
	    find_identity(&before, &module, &name_offset, template_name))
		goto out;
	if (!pad && !spacer_only) {
		after.size = before.size;
		after.data = malloc(after.size ? after.size : 1U);
		if (!after.data) {
			fail("out of memory");
			goto out;
		}
		memcpy(after.data, before.data, before.size);
		memset(after.data + (size_t)name_offset, 0, old_length + 1);
		memcpy(after.data + (size_t)name_offset, new_name, new_length);
		if (parse_image(&after, 0) ||
		    verify_identity(&after, new_name, template_name) ||
		    memcmp(before.data, after.data, (size_t)name_offset) ||
		    memcmp(before.data + (size_t)name_offset + old_length + 1,
			   after.data + (size_t)name_offset + old_length + 1,
			   before.size - (size_t)name_offset - old_length - 1)) {
			fail("legacy identity-only verification failed");
			goto out;
		}
	} else {
		if (analyze_image(&before, pad, template_name, &plan))
			goto out;
		if (before.size > MAX_IMAGE_SIZE - plan.insert_pad) {
			fail("padded image is unreasonably large");
			goto out;
		}
		if (transform(&before, &after, &plan, name_offset, new_name,
			      template_name) ||
		    verify_output(&before, &after, &plan, new_name, template_name))
			goto out;
	}
	printf("instantiate-lp: %s -> %s (%s", template_name, new_name, SECTION_NAME);
	if (pad && plan.text != UINT16_MAX)
		printf(", +%llu NOP bytes in %s", (unsigned long long)pad,
		       section_name(&before, plan.text));
	if (pad && plan.has_spacer)
		printf(", +%llu bytes in %s", (unsigned long long)pad, SPACER_NAME);
	printf(")\n");
	ret = write_image(output, after.data, after.size);
out:
	free(after.data);
	free(before.data);
	return ret;
}
