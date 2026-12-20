#!/usr/bin/env ucode

// Reads sing-box binary rule-sets (.srs), versions 1 through 5.
// A newer version or an unknown item is an error, not an empty list.

let fs = require("fs");
let singbox_rulesets = require("singbox.rulesets");

const NOTICE_DIR = getenv("FORKOP_SRS_ERROR_DIR") || "/var/run/forkop/srs-errors";

const SRS_VERSION_MAX = 5;
const INLINE_LIMIT = 8000;
// sing-box is not started for a larger file. geodata.MAX_DECOMPILE_BYTES is the same number.
const FALLBACK_MAX_BYTES = 524288;
const NOTICE_VERSION = "2";
const PREFIX_LABEL = 13;
const ROOT_LABEL = 10;
const SUFFIX_LABEL = 8;

let select8 = null;

function as_string(value) {
    return value == null ? "" : "" + value;
}

function fail(message) {
    return { ok: false, error: as_string(message) };
}

function reader(data) {
    return { data: as_string(data), i: 0, n: length(as_string(data)), bit: 0, nbit: 0 };
}

function u8(r) {
    if (r.i >= r.n)
        return null;
    let value = ord(substr(r.data, r.i, 1));
    r.i++;
    return value;
}

function skip_bytes(r, count) {
    count = int(count);
    if (count < 0 || r.i + count > r.n)
        return false;
    r.i += count;
    return true;
}

function uvarint(r) {
    let value = 0;
    let shift = 0;
    for (let i = 0; i < 10; i++) {
        let byte = u8(r);
        if (byte == null)
            return null;
        value |= (byte & 127) << shift;
        if ((byte & 128) == 0)
            return value;
        shift += 7;
    }
    return null;
}

function read_u64(r) {
    let value = 0;
    for (let i = 0; i < 8; i++) {
        let byte = u8(r);
        if (byte == null)
            return null;
        value = (value << 8) | byte;
    }
    return value;
}

function read_u16(r) {
    let hi = u8(r);
    let lo = u8(r);
    if (hi == null || lo == null)
        return null;
    return (hi << 8) | lo;
}

function read_bytes(r, count) {
    count = int(count);
    if (count < 0 || r.i + count > r.n)
        return null;
    let value = substr(r.data, r.i, count);
    r.i += count;
    return value;
}

function read_u64_slice(r) {
    let count = uvarint(r);
    if (count == null)
        return null;
    let values = [];
    for (let i = 0; i < count; i++) {
        let value = read_u64(r);
        if (value == null)
            return null;
        push(values, value);
    }
    return values;
}

function read_byte_slice(r) {
    let count = uvarint(r);
    if (count == null)
        return null;
    return read_bytes(r, count);
}

function skip_u16_slice(r) {
    let count = uvarint(r);
    if (count == null)
        return false;
    return skip_bytes(r, count * 2);
}

function skip_u8_slice(r) {
    let count = uvarint(r);
    if (count == null)
        return false;
    return skip_bytes(r, count);
}

function read_strings(r) {
    let count = uvarint(r);
    if (count == null)
        return null;
    let values = [];
    for (let i = 0; i < count; i++) {
        let size = uvarint(r);
        if (size == null)
            return null;
        let value = read_bytes(r, size);
        if (value == null)
            return null;
        push(values, value);
    }
    return values;
}

function skip_strings(r) {
    return read_strings(r) != null;
}

function align_bits(r) {
    r.bit = 0;
    r.nbit = 0;
}

function take_bits(r, count) {
    count = int(count);
    if (count <= 0)
        return 0;
    while (r.nbit < count) {
        let byte = u8(r);
        if (byte == null)
            return null;
        r.bit |= byte << r.nbit;
        r.nbit += 8;
    }
    let mask = (1 << count) - 1;
    let value = r.bit & mask;
    r.bit >>= count;
    r.nbit -= count;
    return value;
}

function ones_count(value, bits) {
    let count = 0;
    for (let i = 0; i < bits; i++)
        if (((value >> i) & 1) != 0)
            count++;
    return count;
}

function ensure_select8() {
    if (select8 != null)
        return;
    select8 = [];
    for (let i = 0; i < 256; i++) {
        let word = i;
        for (let j = 0; j < 8; j++) {
            let zeros = 0;
            let probe = word;
            if (probe == 0)
                zeros = 8;
            else
                while ((probe & 1) == 0) {
                    zeros++;
                    probe >>= 1;
                }
            push(select8, zeros);
            word = word & (word - 1);
        }
    }
}

function index_rank(words) {
    let index = [];
    let count = 0;
    for (let word in words) {
        push(index, count);
        count += ones_count(word, 64);
    }
    push(index, count);
    return index;
}

function index_select(words) {
    let selects = [];
    let bits = length(words) << 6;
    let ith = -1;
    for (let i = 0; i < bits; i++) {
        if (((words[i >> 6] >> (i & 63)) & 1) != 0) {
            ith++;
            if ((ith & 31) == 0)
                push(selects, i);
        }
    }
    return selects;
}

function rank64(words, ranks, index) {
    let word_index = index >> 6;
    let bit = index & 63;
    if (word_index < 0 || word_index >= length(words) || word_index >= length(ranks))
        return null;
    let mask = bit <= 0 ? 0 : ((1 << bit) - 1);
    return ranks[word_index] + ones_count(words[word_index] & mask, bit);
}

function select_one(words, selects, ranks, index) {
    if (index < 0 || (index >> 5) >= length(selects))
        return null;
    let word_index = selects[index >> 5] >> 6;
    while (word_index + 1 < length(ranks) && ranks[word_index + 1] <= index)
        word_index++;
    if (word_index < 0 || word_index >= length(words))
        return null;
    let word = words[word_index];
    let find = index - ranks[word_index];
    let offset = 0;
    let ones = ones_count(word & 4294967295, 32);
    if (ones <= find) {
        find -= ones;
        offset |= 32;
        word >>= 32;
    }
    ones = ones_count(word & 65535, 16);
    if (ones <= find) {
        find -= ones;
        offset |= 16;
        word >>= 16;
    }
    ones = ones_count(word & 255, 8);
    let found;
    if (ones <= find)
        found = select8[((word >> 5) & 2040) | (find - ones)] + offset + 8;
    else
        found = select8[((word & 255) << 3) | find] + offset;
    return (word_index << 6) + found;
}

function count_zeros(words, ranks, index) {
    let ones = rank64(words, ranks, index);
    if (ones == null)
        return null;
    return index - ones;
}

function read_succinct(r) {
    if (u8(r) == null)
        return null;
    let leaves = read_u64_slice(r);
    let bitmap = read_u64_slice(r);
    let labels = read_byte_slice(r);
    if (leaves == null || bitmap == null || labels == null)
        return null;
    let ones = 0;
    let last = -1;
    for (let word_index = 0; word_index < length(bitmap); word_index++) {
        let word = bitmap[word_index];
        ones += ones_count(word, 64);
        if (word != 0) {
            let leading = 0;
            for (let bit = 63; bit >= 0; bit--) {
                if (((word >> bit) & 1) != 0)
                    break;
                leading++;
            }
            last = (word_index << 6) | (63 - leading);
        }
    }
    let zeros = last + 1 - ones;
    if (ones != zeros + 1 || length(labels) != zeros)
        return null;
    let leaf_words = (ones + 63) >> 6;
    while (length(leaves) < leaf_words)
        push(leaves, 0);
    ensure_select8();
    return {
        leaves,
        bitmap,
        labels,
        ranks: index_rank(bitmap),
        selects: index_select(bitmap)
    };
}

function bit_of(words, index) {
    if (index < 0 || (index >> 6) >= length(words))
        return 0;
    return (words[index >> 6] >> (index & 63)) & 1;
}

function succinct_keys(set, limit) {
    let result = [];
    let key = "";
    let stack_node = [ 0 ];
    let stack_bit = [ 0 ];
    let cap = int(limit || 0);
    let kept = 0;
    let more = false;
    if (bit_of(set.leaves, 0) != 0)
        push(result, "");
    while (length(stack_node) > 0) {
        let top = length(stack_node) - 1;
        if (bit_of(set.bitmap, stack_bit[top]) != 0) {
            stack_node = slice(stack_node, 0, top);
            stack_bit = slice(stack_bit, 0, top);
            if (length(stack_node) > 0) {
                key = substr(key, 0, length(key) - 1);
                stack_bit[length(stack_bit) - 1]++;
            }
            continue;
        }
        let label_index = stack_bit[top] - stack_node[top];
        if (label_index < 0 || label_index >= length(set.labels))
            return null;
        key += substr(set.labels, label_index, 1);
        let next_node = count_zeros(set.bitmap, set.ranks, stack_bit[top] + 1);
        if (next_node == null || next_node < 1)
            return null;
        let next_bit = select_one(set.bitmap, set.selects, set.ranks, next_node - 1);
        if (next_bit == null)
            return null;
        next_bit++;
        if (bit_of(set.leaves, next_node) != 0) {
            if (key != "" && cap > 0 && kept >= cap) {
                more = true;
                break;
            }
            push(result, key);
            if (key != "")
                kept++;
        }
        push(stack_node, next_node);
        push(stack_bit, next_bit);
    }
    return { keys: result, more };
}

function reverse_text(value) {
    let parts = [];
    let index = 0;
    let size = length(value);
    while (index < size) {
        let byte = ord(substr(value, index, 1));
        let width = 1;
        if (byte >= 240)
            width = 4;
        else if (byte >= 224)
            width = 3;
        else if (byte >= 192)
            width = 2;
        if (index + width > size)
            width = 1;
        push(parts, substr(value, index, width));
        index += width;
    }
    let out = "";
    for (let i = length(parts) - 1; i >= 0; i--)
        out += parts[i];
    return out;
}

function dump_domains(set, domains, suffixes, limit) {
    let walked = succinct_keys(set, limit);
    if (walked == null || walked.keys == null)
        return null;
    let keys = walked.keys;
    let exact = {};
    let prefix = {};
    let rooted = [];
    for (let key in keys) {
        if (key == "")
            continue;
        key = reverse_text(key);
        let mark = ord(substr(key, 0, 1));
        if (mark == PREFIX_LABEL)
            prefix[substr(key, 1)] = true;
        else if (mark == ROOT_LABEL)
            push(rooted, substr(key, 1));
        else
            exact[key] = true;
    }
    for (let raw in prefix) {
        if (length(raw) > 0 && ord(substr(raw, 0, 1)) == 46) {
            let host = substr(raw, 1);
            if (exact[host]) {
                delete exact[host];
                push(suffixes, host);
                continue;
            }
        }
        push(suffixes, raw);
    }
    for (let host in rooted)
        push(suffixes, host);
    for (let host in exact)
        push(domains, host);
    return walked.more == true;
}

function dump_adguard(set, domains, suffixes, keywords, limit) {
    let walked = succinct_keys(set, limit);
    if (walked == null || walked.keys == null)
        return null;
    let keys = walked.keys;
    for (let key in keys) {
        if (key == "")
            continue;
        key = reverse_text(key);
        let mark = ord(substr(key, 0, 1));
        let suffix = false;
        let anchored = false;
        if (mark == PREFIX_LABEL)
            key = substr(key, 1);
        else if (mark == ROOT_LABEL) {
            key = substr(key, 1);
            suffix = true;
        }
        else
            anchored = true;
        if (length(key) > 0 && ord(substr(key, length(key) - 1, 1)) == SUFFIX_LABEL)
            key = substr(key, 0, length(key) - 1);
        if (suffix)
            key = "||" + key;
        else if (anchored)
            key = "|" + key;
        if (index(key, "@@") == 0 || index(key, "!") == 0 || index(key, "*") >= 0 || index(key, "/") >= 0)
            continue;
        let host = key;
        if (index(host, "||") == 0) {
            host = substr(host, 2);
            if (length(host) > 0 && ord(substr(host, length(host) - 1, 1)) == 94)
                host = substr(host, 0, length(host) - 1);
            if (host != "")
                push(suffixes, host);
            continue;
        }
        if (index(host, "|") == 0) {
            host = substr(host, 1);
            if (length(host) > 0 && ord(substr(host, length(host) - 1, 1)) == 94)
                host = substr(host, 0, length(host) - 1);
            if (host != "")
                push(domains, host);
            continue;
        }
        if (length(host) > 0 && ord(substr(host, length(host) - 1, 1)) == 94)
            host = substr(host, 0, length(host) - 1);
        if (host != "")
            push(keywords, host);
    }
    return walked.more == true;
}

function address_bit(text, index) {
    let byte = ord(substr(text, index >> 3, 1));
    return (byte >> (7 - (index & 7))) & 1;
}

function trailing_zeros(text) {
    let bits = length(text) * 8;
    let count = 0;
    for (let index = bits - 1; index >= 0; index--) {
        if (address_bit(text, index) != 0)
            return count;
        count++;
    }
    return bits;
}

function set_address_bit(bytes, index, bit) {
    let at = index >> 3;
    let shift = 7 - (index & 7);
    if (bit)
        bytes[at] |= 1 << shift;
    else
        bytes[at] &= 255 ^ (1 << shift);
}

function with_low_bits(text, size) {
    let bytes = [];
    for (let i = 0; i < length(text); i++)
        push(bytes, ord(substr(text, i, 1)));
    let bits = length(text) * 8;
    for (let pos = 0; pos < size; pos++)
        set_address_bit(bytes, bits - 1 - pos, 1);
    let out = "";
    for (let byte in bytes)
        out += chr(byte);
    return out;
}

function add_power(text, size) {
    let bytes = [];
    for (let i = 0; i < length(text); i++)
        push(bytes, ord(substr(text, i, 1)));
    let bits = length(text) * 8;
    let carry = 1;
    let pos = size;
    while (carry && pos < bits) {
        let index = bits - 1 - pos;
        let at = index >> 3;
        let shift = 7 - (index & 7);
        let sum = ((bytes[at] >> shift) & 1) + carry;
        set_address_bit(bytes, index, sum & 1);
        carry = sum >> 1;
        pos++;
    }
    let out = "";
    for (let byte in bytes)
        out += chr(byte);
    return { value: out, overflow: carry != 0 };
}

function compare_bytes(left, right) {
    let size = length(left);
    for (let i = 0; i < size; i++) {
        let a = ord(substr(left, i, 1));
        let b = ord(substr(right, i, 1));
        if (a < b)
            return -1;
        if (a > b)
            return 1;
    }
    return 0;
}

function format_address(text) {
    if (length(text) == 4)
        return ord(substr(text, 0, 1)) + "." + ord(substr(text, 1, 1)) + "." +
            ord(substr(text, 2, 1)) + "." + ord(substr(text, 3, 1));
    let parts = [];
    for (let i = 0; i < 16; i += 2)
        push(parts, sprintf("%x", (ord(substr(text, i, 1)) << 8) | ord(substr(text, i + 1, 1))));
    return join(":", parts);
}

function range_to_prefixes(from, to) {
    let prefixes = [];
    let guard = 0;
    while (compare_bytes(from, to) <= 0 && guard < 4096) {
        guard++;
        let bits = length(from) * 8;
        let size = trailing_zeros(from);
        while (size > 0 && compare_bytes(with_low_bits(from, size), to) > 0)
            size--;
        push(prefixes, format_address(from) + "/" + as_string(bits - size));
        if (size == bits)
            break;
        let next = add_power(from, size);
        if (next.overflow || compare_bytes(next.value, from) <= 0)
            break;
        from = next.value;
    }
    return prefixes;
}

function read_address(r) {
    let size = uvarint(r);
    if (size != 4 && size != 16)
        return null;
    let bytes = read_bytes(r, size);
    if (bytes == null || length(bytes) != size)
        return null;
    if (size == 4)
        return bytes;
    return bytes;
}

function read_ip_set(r, into) {
    let version = u8(r);
    if (version != 1)
        return false;
    let count = read_u64(r);
    if (count == null)
        return false;
    for (let i = 0; i < count; i++) {
        let from = read_address(r);
        let to = read_address(r);
        if (from == null || to == null || length(from) != length(to))
            return false;
        for (let prefix in range_to_prefixes(from, to))
            push(into, prefix);
    }
    return true;
}

function read_prefix(r) {
    let size = uvarint(r);
    if (size != 4 && size != 16)
        return false;
    if (read_bytes(r, size) == null || u8(r) == null)
        return false;
    return true;
}

function skip_prefixes(r) {
    let count = uvarint(r);
    if (count == null)
        return false;
    for (let i = 0; i < count; i++)
        if (!read_prefix(r))
            return false;
    return true;
}

let inflate_length_base = [ 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 ];
let inflate_length_extra = [ 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 ];
let inflate_distance_base = [ 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 ];
let inflate_distance_extra = [ 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 ];
let inflate_code_order = [ 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 ];

function huffman_decode(r, lengths) {
    let counts = [];
    for (let i = 0; i < 16; i++)
        push(counts, 0);
    for (let length in lengths)
        if (length > 0 && length < 16)
            counts[length]++;
    let next = [];
    let code = 0;
    for (let bits = 0; bits < 16; bits++) {
        push(next, code);
        code = (code + counts[bits]) << 1;
    }
    let symbols = [];
    for (let bits = 0; bits < 16; bits++)
        push(symbols, {});
    for (let symbol = 0; symbol < length(lengths); symbol++) {
        let bits = lengths[symbol];
        if (bits > 0) {
            symbols[bits][next[bits]] = symbol;
            next[bits]++;
        }
    }
    return symbols;
}

function read_symbol(r, symbols) {
    let code = 0;
    for (let bits = 1; bits <= 15; bits++) {
        let bit = take_bits(r, 1);
        if (bit == null)
            return null;
        code = (code << 1) | bit;
        let found = symbols[bits][code];
        if (found != null)
            return found;
    }
    return null;
}

function fixed_lengths() {
    let lengths = [];
    for (let symbol = 0; symbol <= 287; symbol++) {
        if (symbol <= 143)
            push(lengths, 8);
        else if (symbol <= 255)
            push(lengths, 9);
        else if (symbol <= 279)
            push(lengths, 7);
        else
            push(lengths, 8);
    }
    return lengths;
}

function fixed_distances() {
    let lengths = [];
    for (let i = 0; i < 32; i++)
        push(lengths, 5);
    return lengths;
}

const INFLATE_MAX = 16777216;
const INFLATE_WINDOW = 32768;
const INFLATE_PIECE = 2048;

function inflate_new() {
    return { chunks: [], pending: [], pending_len: 0, total: 0, wparts: [], wlen: 0 };
}

function window_add(w, bytes) {
    let n = length(bytes);
    if (n <= 0)
        return true;
    push(w.wparts, bytes);
    w.wlen += n;
    if (w.wlen <= INFLATE_WINDOW * 2)
        return true;
    let all = join("", w.wparts);
    all = substr(all, length(all) - INFLATE_WINDOW);
    w.wparts = [ all ];
    w.wlen = length(all);
    return true;
}

function window_last(w, dist, take) {
    if (dist <= 0 || take <= 0 || take > dist || dist > w.wlen)
        return null;
    let need = dist;
    let acc = [];
    for (let i = length(w.wparts) - 1; i >= 0; i--) {
        let part = w.wparts[i];
        let n = length(part);
        if (n >= need) {
            push(acc, substr(part, n - need, need));
            need = 0;
            break;
        }
        push(acc, part);
        need -= n;
    }
    if (need != 0)
        return null;
    let ordered = [];
    for (let i = length(acc) - 1; i >= 0; i--)
        push(ordered, acc[i]);
    let block = join("", ordered);
    if (take == dist)
        return block;
    return substr(block, 0, take);
}

function inflate_seal(w) {
    if (w.pending_len <= 0)
        return true;
    let bytes = join("", w.pending);
    w.pending = [];
    w.pending_len = 0;
    push(w.chunks, bytes);
    return window_add(w, bytes);
}

function inflate_emit(w, bytes) {
    let n = length(bytes);
    if (n <= 0)
        return true;
    if (n > INFLATE_MAX - w.total)
        return false;
    w.total += n;
    push(w.chunks, bytes);
    return window_add(w, bytes);
}

function inflate_byte(w, symbol) {
    if (w.total >= INFLATE_MAX)
        return false;
    w.total++;
    push(w.pending, chr(symbol));
    w.pending_len++;
    if (w.pending_len >= INFLATE_PIECE)
        return inflate_seal(w);
    return true;
}

function inflate_copy(w, dist, size) {
    if (!inflate_seal(w))
        return false;
    if (dist <= 0 || size <= 0 || dist > w.total || dist > INFLATE_WINDOW)
        return false;
    if (size > INFLATE_MAX - w.total)
        return false;
    let pattern = window_last(w, dist, dist);
    if (pattern == null)
        return false;
    if (size <= dist)
        return inflate_emit(w, substr(pattern, 0, size));
    let block = pattern;
    while (length(block) < size) {
        let grow = size - length(block);
        if (grow > length(block))
            grow = length(block);
        block = block + substr(block, 0, grow);
    }
    if (length(block) > size)
        block = substr(block, 0, size);
    return inflate_emit(w, block);
}

function inflate_block(r, w, literal, distance) {
    while (w.total < INFLATE_MAX) {
        let symbol = read_symbol(r, literal);
        if (symbol == null)
            return false;
        if (symbol < 256) {
            if (!inflate_byte(w, symbol))
                return false;
            continue;
        }
        if (symbol == 256)
            return inflate_seal(w);
        let index = symbol - 257;
        if (index < 0 || index >= length(inflate_length_base))
            return false;
        let extra = take_bits(r, inflate_length_extra[index]);
        if (extra == null)
            return false;
        let size = inflate_length_base[index] + extra;
        let dist_symbol = read_symbol(r, distance);
        if (dist_symbol == null || dist_symbol >= length(inflate_distance_base))
            return false;
        extra = take_bits(r, inflate_distance_extra[dist_symbol]);
        if (extra == null)
            return false;
        let dist = inflate_distance_base[dist_symbol] + extra;
        if (!inflate_copy(w, dist, size))
            return false;
    }
    return false;
}

function dynamic_lengths(r) {
    let literal_count = take_bits(r, 5);
    let distance_count = take_bits(r, 5);
    let code_count = take_bits(r, 4);
    if (literal_count == null || distance_count == null || code_count == null)
        return null;
    literal_count += 257;
    distance_count += 1;
    code_count += 4;
    let code_lengths = [];
    for (let i = 0; i < 19; i++)
        push(code_lengths, 0);
    for (let i = 0; i < code_count; i++) {
        let bits = take_bits(r, 3);
        if (bits == null)
            return null;
        code_lengths[inflate_code_order[i]] = bits;
    }
    let coder = huffman_decode(r, code_lengths);
    let total = literal_count + distance_count;
    let lengths = [];
    while (length(lengths) < total) {
        let symbol = read_symbol(r, coder);
        if (symbol == null)
            return null;
        if (symbol < 16) {
            push(lengths, symbol);
            continue;
        }
        let repeat = 0;
        let value = 0;
        if (symbol == 16) {
            if (length(lengths) == 0)
                return null;
            value = lengths[length(lengths) - 1];
            repeat = take_bits(r, 2);
            if (repeat == null)
                return null;
            repeat += 3;
        }
        else if (symbol == 17) {
            repeat = take_bits(r, 3);
            if (repeat == null)
                return null;
            repeat += 3;
        }
        else if (symbol == 18) {
            repeat = take_bits(r, 7);
            if (repeat == null)
                return null;
            repeat += 11;
        }
        else
            return null;
        for (let i = 0; i < repeat; i++)
            push(lengths, value);
    }
    if (length(lengths) != total)
        return null;
    return {
        literal: huffman_decode(r, slice(lengths, 0, literal_count)),
        distance: huffman_decode(r, slice(lengths, literal_count, total))
    };
}

function inflate_zlib(data) {
    let r = reader(data);
    let cmf = u8(r);
    let flg = u8(r);
    if (cmf == null || flg == null || (cmf & 15) != 8)
        return null;
    if (((cmf << 8) + flg) % 31 != 0)
        return null;
    let w = inflate_new();
    let final = 0;
    while (!final) {
        final = take_bits(r, 1);
        let kind = take_bits(r, 2);
        if (final == null || kind == null)
            return null;
        if (kind == 0) {
            align_bits(r);
            let size = read_u16(r);
            let complement = read_u16(r);
            if (size == null || complement == null || (size ^ 65535) != complement)
                return null;
            // Stored lengths are little-endian. read_u16 is big-endian, so swap.
            size = ((size & 255) << 8) | (size >> 8);
            let stored = read_bytes(r, size);
            if (stored == null || !inflate_seal(w) || !inflate_emit(w, stored))
                return null;
            continue;
        }
        let tables = null;
        if (kind == 1)
            tables = { literal: huffman_decode(r, fixed_lengths()), distance: huffman_decode(r, fixed_distances()) };
        else if (kind == 2)
            tables = dynamic_lengths(r);
        else
            return null;
        if (tables == null || !inflate_block(r, w, tables.literal, tables.distance))
            return null;
    }
    if (!inflate_seal(w))
        return null;
    w.wparts = [];
    let out = join("", w.chunks);
    w.chunks = [];
    return out;
}

function blank_found() {
    return { domains: [], suffixes: [], keywords: [], regexes: [], ips: [], error: "", skipped: false, truncated: false };
}

function has_matchers(found) {
    return length(found.domains) + length(found.suffixes) + length(found.keywords) +
        length(found.regexes) + length(found.ips) > 0;
}

function matcher_count(found) {
    return length(found.domains) + length(found.suffixes) + length(found.keywords) +
        length(found.regexes) + length(found.ips);
}

function room_for(parent, local) {
    let left = INLINE_LIMIT - matcher_count(parent) - matcher_count(local);
    if (left < 0)
        return 0;
    return left;
}

function cap_list(found, name, values, left) {
    if (left < 0)
        left = 0;
    if (length(values) > left) {
        found[name] = slice(values, 0, left);
        found.truncated = true;
        return 0;
    }
    return left - length(values);
}

function cap_found(found) {
    let left = INLINE_LIMIT;
    left = cap_list(found, "domains", found.domains, left);
    left = cap_list(found, "suffixes", found.suffixes, left);
    left = cap_list(found, "keywords", found.keywords, left);
    left = cap_list(found, "regexes", found.regexes, left);
    cap_list(found, "ips", found.ips, left);
}

function merge_found(into, part) {
    for (let value in part.domains)
        push(into.domains, value);
    for (let value in part.suffixes)
        push(into.suffixes, value);
    for (let value in part.keywords)
        push(into.keywords, value);
    for (let value in part.regexes)
        push(into.regexes, value);
    for (let value in part.ips)
        push(into.ips, value);
    if (part.skipped == true)
        into.skipped = true;
    if (part.truncated == true)
        into.truncated = true;
    if (as_string(part.error) != "" && as_string(into.error) == "")
        into.error = part.error;
}

function read_default_rule(r, found, depth) {
    let local = blank_found();
    let extra = false;
    while (true) {
        let item = u8(r);
        if (item == null)
            return false;
        if (item == 3 || item == 4) {
            let values = read_strings(r);
            if (values == null)
                return false;
            for (let value in values) {
                if (room_for(found, local) <= 0) {
                    local.truncated = true;
                    break;
                }
                if (item == 3)
                    push(local.keywords, value);
                else
                    push(local.regexes, value);
            }
        }
        else if (item == 2 || item == 16) {
            let set = read_succinct(r);
            if (set == null)
                return false;
            let budget = room_for(found, local);
            if (budget <= 0) {
                let probe = succinct_keys(set, 1);
                if (probe == null)
                    return false;
                for (let key in probe.keys) {
                    if (key != "") {
                        local.truncated = true;
                        break;
                    }
                }
            }
            else {
                let more = item == 2
                    ? dump_domains(set, local.domains, local.suffixes, budget)
                    : dump_adguard(set, local.domains, local.suffixes, local.keywords, budget);
                if (more == null)
                    return false;
                if (more == true)
                    local.truncated = true;
            }
        }
        else if (item == 6) {
            let bucket = [];
            if (!read_ip_set(r, bucket))
                return false;
            for (let prefix in bucket) {
                if (room_for(found, local) <= 0) {
                    local.truncated = true;
                    break;
                }
                push(local.ips, prefix);
            }
        }
        else if (item == 5) {
            extra = true;
            if (!read_ip_set(r, []))
                return false;
        }
        else if (item == 0 || item == 7 || item == 9) {
            extra = true;
            if (!skip_u16_slice(r))
                return false;
        }
        else if (item == 1 || item == 8 || item == 10 || item == 11 || item == 12 || item == 13 || item == 14 || item == 15 || item == 17 || item == 23) {
            extra = true;
            if (read_strings(r) == null)
                return false;
        }
        else if (item == 18) {
            extra = true;
            if (!skip_u8_slice(r))
                return false;
        }
        else if (item == 19 || item == 20) {
            extra = true;
        }
        else if (item == 21) {
            extra = true;
            let groups = uvarint(r);
            if (groups == null)
                return false;
            for (let i = 0; i < groups; i++) {
                if (u8(r) == null || !skip_prefixes(r))
                    return false;
            }
        }
        else if (item == 22) {
            extra = true;
            if (!skip_prefixes(r))
                return false;
        }
        else if (item == 255) {
            let invert = u8(r);
            if (invert == null)
                return false;
            if ((invert != 0 || extra) && has_matchers(local))
                found.skipped = true;
            else
                merge_found(found, local);
            return true;
        }
        else {
            found.error = "unknown rule item " + item;
            return false;
        }
    }
}

function read_rule(r, found, depth) {
    if (depth > 100) {
        found.error = "logical rule nested too deep";
        return false;
    }
    let kind = u8(r);
    if (kind == null)
        return false;
    if (kind == 0)
        return read_default_rule(r, found, depth);
    if (kind != 1) {
        found.error = "unknown rule type " + as_string(kind);
        return false;
    }
    let mode = u8(r);
    if (mode != 0 && mode != 1) {
        found.error = "unknown logical mode";
        return false;
    }
    let count = uvarint(r);
    if (count == null)
        return false;
    let temp = blank_found();
    for (let i = 0; i < count; i++) {
        if (!read_rule(r, temp, depth + 1)) {
            if (as_string(temp.error) != "")
                found.error = temp.error;
            return false;
        }
    }
    let invert = u8(r);
    if (invert == null)
        return false;
    if (mode == 0 || invert != 0) {
        if (has_matchers(temp) || temp.skipped == true)
            found.skipped = true;
        return true;
    }
    merge_found(found, temp);
    return true;
}

function read_srs(data) {
    let r = reader(data);
    let magic = read_bytes(r, 3);
    if (magic != "SRS")
        return fail("not an srs file");
    let version = u8(r);
    if (version == null)
        return fail("truncated srs header");
    if (version < 1 || version > SRS_VERSION_MAX)
        return fail("unsupported srs version " + version);
    let plain = inflate_zlib(substr(r.data, r.i));
    if (plain == null)
        return fail("srs zlib data is not readable");
    let body = reader(plain);
    let count = uvarint(body);
    if (count == null)
        return fail("truncated srs rules");
    let found = blank_found();
    for (let i = 0; i < count; i++) {
        if (found.truncated == true || matcher_count(found) >= INLINE_LIMIT) {
            found.truncated = true;
            break;
        }
        if (!read_rule(body, found, 0))
            return fail(found.error != "" ? found.error : "truncated srs rule");
    }
    cap_found(found);
    return {
        ok: true,
        version,
        domains: found.domains,
        suffixes: found.suffixes,
        keywords: found.keywords,
        regexes: found.regexes,
        ips: found.ips,
        skipped: found.skipped == true,
        truncated: found.truncated == true
    };
}

function read_path(path) {
    path = as_string(path);
    let data = fs.readfile(path);
    if (data == null)
        return fail("srs file is not readable");
    return read_srs(data);
}

function file_stamp(path) {
    let stat = fs.stat(as_string(path));
    if (stat == null)
        return null;
    let size = stat.size;
    if (size == null)
        size = stat.length;
    return { size: int(size || 0), mtime: int(stat.mtime || 0) };
}

function notice_path(path) {
    return NOTICE_DIR + "/" + singbox_rulesets.hash12(as_string(path));
}

function matcher_total(parsed) {
    return length(parsed.domains) + length(parsed.suffixes) + length(parsed.keywords) +
        length(parsed.regexes) + length(parsed.ips);
}

function native_kind(parsed) {
    let over = parsed.truncated == true || matcher_total(parsed) > INLINE_LIMIT;
    let partial = parsed.skipped == true;
    if (partial && over)
        return "truncated-partial";
    if (partial)
        return "partial";
    if (over)
        return "truncated";
    return "ok";
}

function shell_quote(value) {
    return "'" + replace(as_string(value), /'/g, "'\\''") + "'";
}

function sing_box_bin() {
    let path = getenv("FORKOP_SING_BOX_BIN");
    if (path == null || path == "")
        path = getenv("SING_BOX_BIN");
    if (path == null || path == "")
        path = "/usr/bin/sing-box";
    return as_string(path);
}

function sing_box_present() {
    return fs.stat(sing_box_bin()) != null;
}

function sing_box_reads(path) {
    let bin = sing_box_present() ? sing_box_bin() : "";
    if (bin == "")
        return false;
    let stamp = file_stamp(path);
    if (stamp == null)
        return false;
    let timeout = "";
    if (fs.stat("/usr/bin/timeout") != null)
        timeout = "/usr/bin/timeout";
    else if (fs.stat("/bin/timeout") != null)
        timeout = "/bin/timeout";
    if (timeout == "" && stamp.size > 131072)
        return false;
    system("mkdir -p /tmp/forkop-stage >/dev/null 2>&1");
    let tmp = "/tmp/forkop-stage/" + singbox_rulesets.hash12(path) + ".warn." + as_string(clock()[0]);
    let command = shell_quote(bin) + " rule-set decompile " + shell_quote(path) + " -o " + shell_quote(tmp) + " >/dev/null 2>&1";
    if (timeout != "")
        command = shell_quote(timeout) + " 8 " + command;
    let status = system(command);
    try { fs.unlink(tmp); } catch (e) { }
    return status == 0;
}

function ensure_notice_dir() {
    if (fs.stat(NOTICE_DIR) != null)
        return true;
    system("mkdir -p '" + replace(NOTICE_DIR, /'/g, "'\\''") + "' >/dev/null 2>&1");
    return fs.stat(NOTICE_DIR) != null;
}

function write_notice(path, stamp, kind) {
    if (stamp == null || !ensure_notice_dir())
        return false;
    return fs.writefile(notice_path(path), stamp.size + " " + stamp.mtime + " " + as_string(kind) + " " + NOTICE_VERSION + "\n") != null;
}

function read_notice(path, stamp) {
    if (stamp == null)
        return "";
    let text = fs.readfile(notice_path(path));
    if (text == null)
        return "";
    let parts = split(replace(as_string(text), /\n/g, ""), " ");
    if (length(parts) < 4 || as_string(parts[3]) != NOTICE_VERSION)
        return "";
    if (int(parts[0]) != stamp.size || int(parts[1]) != stamp.mtime)
        return "";
    return as_string(parts[2]);
}

function problem_kind(error) {
    if (index(as_string(error), "unsupported srs version") >= 0)
        return "version";
    return "broken";
}

// "" when the file can be used as-is.
// truncated: more than INLINE_LIMIT entries, the first ones are kept.
// partial: an and/except rule was skipped. version/broken: nobody could read the file.
function problem(path) {
    path = as_string(path);
    let stamp = file_stamp(path);
    if (stamp == null || stamp.size <= 0)
        return "";
    let saved = read_notice(path, stamp);
    if (saved == "ok")
        return "";
    if (saved == "version" || saved == "broken" || saved == "truncated" || saved == "partial" || saved == "truncated-partial")
        return saved;
    let parsed = read_path(path);
    if (type(parsed) == "object" && parsed.ok == true) {
        let kind = native_kind(parsed);
        write_notice(path, stamp, kind);
        return kind == "ok" ? "" : kind;
    }
    let kind = problem_kind(type(parsed) == "object" ? parsed.error : "");
    if (stamp.size <= FALLBACK_MAX_BYTES && sing_box_reads(path)) {
        write_notice(path, stamp, "ok");
        return "";
    }
    write_notice(path, stamp, kind);
    return kind;
}

function remember(path, kind) {
    let stamp = file_stamp(path);
    if (stamp == null)
        return false;
    return write_notice(path, stamp, kind);
}

function module_exports() {
    return { read_srs, read_path, problem, remember, problem_kind, SRS_VERSION_MAX };
}

if ((sourcepath(1) != null && sourcepath(1) != "") || ARGV[0] == null)
    return module_exports();
