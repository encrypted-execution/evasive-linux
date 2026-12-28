// SPDX-License-Identifier: Apache-2.0
/*
 * Instantiate the verified lp_runtime.ko carrier with a new compiled module
 * name. Only __this_module.name in .gnu.linkonce.this_module is changed;
 * every other byte is preserved. This avoids an in-guest compiler while
 * letting each fused livepatch carrier have its real klp/module identity.
 */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SECTION_NAME ".gnu.linkonce.this_module"
#define TEMPLATE_NAME "lp_runtime"
#define MAX_IMAGE_SIZE (64U * 1024U * 1024U)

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

static int in_range(size_t offset, size_t length, size_t size)
{
	return offset <= size && length <= size - offset;
}

static int read_image(const char *path, unsigned char **data, size_t *size)
{
	FILE *file = fopen(path, "rb");
	long length;

	if (!file) {
		fprintf(stderr, "instantiate-lp: open %s: %s\n", path,
			strerror(errno));
		return 1;
	}
	if (fseek(file, 0, SEEK_END) || (length = ftell(file)) < 0 ||
	    fseek(file, 0, SEEK_SET)) {
		fprintf(stderr, "instantiate-lp: size %s failed\n", path);
		fclose(file);
		return 1;
	}
	if ((unsigned long)length > MAX_IMAGE_SIZE) {
		fprintf(stderr, "instantiate-lp: unreasonable image size\n");
		fclose(file);
		return 1;
	}
	*data = malloc((size_t)length ? (size_t)length : 1U);
	if (!*data) {
		fclose(file);
		return 1;
	}
	*size = (size_t)length;
	if (*size && fread(*data, 1, *size, file) != *size) {
		fprintf(stderr, "instantiate-lp: short read on %s\n", path);
		free(*data);
		fclose(file);
		return 1;
	}
	if (fclose(file)) {
		free(*data);
		return 1;
	}
	return 0;
}

static int write_image(const char *path, const unsigned char *data, size_t size)
{
	FILE *file = fopen(path, "wb");
	int failed = 0;

	if (!file) {
		fprintf(stderr, "instantiate-lp: create %s: %s\n", path,
			strerror(errno));
		return 1;
	}
	if (size && fwrite(data, 1, size, file) != size)
		failed = 1;
	if (fclose(file))
		failed = 1;
	if (failed) {
		fprintf(stderr, "instantiate-lp: incomplete write on %s\n", path);
		return 1;
	}
	return 0;
}

int main(int argc, char **argv)
{
	unsigned char *data;
	const unsigned char *sections;
	const unsigned char *names;
	size_t size, i, name_offset, matches = 0;
	uint64_t table, entry_size, count, strings_index, strings_offset;
	uint64_t strings_size;
	const char *new_name;
	size_t new_length, old_length;
	int ret = 1;

	if (argc != 4) {
		fprintf(stderr, "usage: instantiate-lp TEMPLATE.ko OUTPUT.ko lp_NN\n");
		return 2;
	}
	new_name = argv[3];
	new_length = strlen(new_name);
	old_length = strlen(TEMPLATE_NAME);
	if (!new_length || new_length > old_length || new_name[0] == '/' ||
	    strchr(new_name, ' ')) {
		fprintf(stderr, "instantiate-lp: invalid or overlong module name\n");
		return 2;
	}
	if (read_image(argv[1], &data, &size))
		return 1;
	if (size < 64 || memcmp(data, "\177ELF\2\1\1", 6)) {
		fprintf(stderr, "instantiate-lp: expected little-endian ELF64\n");
		goto out;
	}
	table = u64(data + 40);
	entry_size = u16(data + 58);
	count = u16(data + 60);
	strings_index = u16(data + 62);
	if (entry_size < 64 || count == 0 || strings_index >= count ||
	    !in_range((size_t)table, (size_t)(entry_size * count), size)) {
		fprintf(stderr, "instantiate-lp: malformed section table\n");
		goto out;
	}
	sections = data + table;
	if (!in_range((size_t)(strings_index * entry_size), 64,
		      (size_t)(entry_size * count))) {
		fprintf(stderr, "instantiate-lp: malformed string section index\n");
		goto out;
	}
	strings_offset = u64(sections + strings_index * entry_size + 24);
	strings_size = u64(sections + strings_index * entry_size + 32);
	if (!in_range((size_t)strings_offset, (size_t)strings_size, size)) {
		fprintf(stderr, "instantiate-lp: malformed section names\n");
		goto out;
	}
	names = data + strings_offset;
	for (i = 0; i < count; i++) {
		const unsigned char *section = sections + i * entry_size;
		uint32_t name_index = u32(section);
		uint64_t offset = u64(section + 24);
		uint64_t section_size = u64(section + 32);
		const char *name;

		if (name_index >= strings_size ||
		    !in_range((size_t)offset, (size_t)section_size, size))
			continue;
		name = (const char *)names + name_index;
		if (strcmp(name, SECTION_NAME))
			continue;
		/* struct module is itself randomized with RANDSTRUCT_FULL. Never
		 * use a fixed name offset: find exactly one whole name string. */
		name_offset = 0;
		matches = 0;
		for (i = 0; i + old_length < section_size; i++) {
			if (!memcmp(data + offset + i, TEMPLATE_NAME,
				    old_length + 1)) {
				name_offset = (size_t)offset + i;
				matches++;
			}
		}
		if (matches != 1) {
			fprintf(stderr,
				"instantiate-lp: expected one template identity in %s, found %zu\n",
				SECTION_NAME, matches);
			goto out;
		}
		memset(data + name_offset, 0, old_length + 1);
		memcpy(data + name_offset, new_name, new_length);
		printf("instantiate-lp: %s -> %s (%s only)\n",
		       TEMPLATE_NAME, new_name, SECTION_NAME);
		ret = write_image(argv[2], data, size);
		goto out;
	}
	fprintf(stderr, "instantiate-lp: required section not found\n");
out:
	free(data);
	return ret;
}
