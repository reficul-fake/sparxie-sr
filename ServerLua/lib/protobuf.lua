-- Schema-free protobuf fields. Lists preserve order, duplicates and unknown tags.
local pb = {}
local function varint(value)
    local bytes = {}
    repeat
        local byte = value & 0x7f
        value = value >> 7
        bytes[#bytes + 1] = string.char(byte | (value ~= 0 and 0x80 or 0))
    until value == 0
    return table.concat(bytes)
end
local function read_varint(bytes, offset)
    local result, shift = 0, 0
    while true do
        local byte = assert(bytes:byte(offset), "truncated protobuf varint")
        offset = offset + 1
        result = result | ((byte & 0x7f) << shift)
        if byte < 0x80 then return result, offset end
        shift = shift + 7
        assert(shift < 70, "invalid protobuf varint")
    end
end
function pb.decode(bytes)
    local fields, offset = {}, 1
    while offset <= #bytes do
        local key; key, offset = read_varint(bytes, offset)
        local tag, wire, value = key >> 3, key & 7
        assert(tag > 0, "invalid protobuf tag")
        if wire == 0 then
            value, offset = read_varint(bytes, offset)
        elseif wire == 1 or wire == 5 then
            local size = wire == 1 and 8 or 4
            assert(offset + size - 1 <= #bytes, "truncated protobuf fixed value")
            value = bytes:sub(offset, offset + size - 1)
            offset = offset + size
        elseif wire == 2 then
            local size; size, offset = read_varint(bytes, offset)
            assert(size >= 0 and offset + size - 1 <= #bytes, "truncated protobuf bytes")
            value = bytes:sub(offset, offset + size - 1)
            offset = offset + size
        else error("unsupported protobuf wire type: " .. wire) end
        fields[#fields + 1] = { tag = tag, wire = wire, value = value }
    end
    return fields
end
function pb.encode(fields)
    local out = {}
    for _, field in ipairs(fields) do
        out[#out + 1] = varint((field.tag << 3) | field.wire)
        if field.wire == 0 then
            out[#out + 1] = varint(field.value)
        elseif field.wire == 2 then
            out[#out + 1] = varint(#field.value)
            out[#out + 1] = field.value
        elseif field.wire == 1 or field.wire == 5 then
            assert(#field.value == (field.wire == 1 and 8 or 4), "wrong protobuf fixed size")
            out[#out + 1] = field.value
        else error("unsupported protobuf wire type: " .. field.wire) end
    end
    return table.concat(out)
end
function pb.find(fields, tag)
    for _, field in ipairs(fields) do if field.tag == tag then return field end end
end
function pb.remove(fields, tag)
    for i = #fields, 1, -1 do if fields[i].tag == tag then table.remove(fields, i) end end
    return fields
end
function pb.set(fields, tag, wire, value)
    local existing = pb.find(fields, tag)
    if existing then existing.wire, existing.value = wire, value
    else fields[#fields + 1] = { tag = tag, wire = wire, value = value } end
    return fields
end
function pb.add(fields, tag, wire, value)
    fields[#fields + 1] = { tag = tag, wire = wire, value = value }
    return fields
end
function pb.packed(bytes)
    local values, offset = {}, 1
    while offset <= #bytes do
        local value; value, offset = read_varint(bytes, offset)
        values[#values + 1] = value
    end
    return values
end
function pb.pack(values)
    local out = {}
    for i, value in ipairs(values) do out[i] = varint(value) end
    return table.concat(out)
end
pb.varint = varint
return pb
