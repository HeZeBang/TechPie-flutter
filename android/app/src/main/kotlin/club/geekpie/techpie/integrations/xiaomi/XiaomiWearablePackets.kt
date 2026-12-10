package club.geekpie.techpie.integrations.xiaomi

import org.json.JSONObject

private const val MAX_PACKET_BYTES = 2400
private const val MAX_PAYLOAD_BYTES = 131_072
private const val MAX_PACKETS = 64

/** Encodes the existing V1 envelope within the complete UTF-8 packet budget. */
internal fun wearablePackets(payload: String): List<ByteArray> {
    val encoded = payload.toByteArray(Charsets.UTF_8)
    require(encoded.size <= MAX_PAYLOAD_BYTES) { "Message is too large" }
    if (encoded.size <= MAX_PACKET_BYTES) return listOf(encoded)

    val type = JSONObject(payload).optString("t", "snap") + ".chunk"
    fun packet(index: Int, total: Int, data: String): ByteArray =
        JSONObject().put("t", type).put("seq", index).put("total", total).put("data", data)
            .toString().toByteArray(Charsets.UTF_8)
    val budget = MAX_PACKET_BYTES - packet(MAX_PACKETS - 1, MAX_PACKETS, "").size
    val chunks = splitWearablePayload(payload, budget, JSONObject::quote)
    return chunks.mapIndexed { index, data ->
        packet(index, chunks.size, data).also {
            require(it.size <= MAX_PACKET_BYTES) { "Encoded packet is too large" }
        }
    }
}

internal fun splitWearablePayload(payload: String, budget: Int, quote: (String) -> String): List<String> {
    require(budget >= 12) { "Message envelope is too large" }
    val chunks = mutableListOf<String>()
    val slashBytes = quote("/").length - 2
    val slashAfterAngleBytes = quote("</").length - 3
    var start = 0
    var cursor = 0
    var size = 0
    while (cursor < payload.length) {
        val codePoint = payload.codePointAt(cursor)
        val end = cursor + Character.charCount(codePoint)
        val cost = when (codePoint) {
            '/'.code -> if (cursor > start && payload[cursor - 1] == '<') slashAfterAngleBytes else slashBytes
            '"'.code, '\\'.code -> 2
            in 0x20..0x7e -> 1
            else -> quote(payload.substring(cursor, end)).toByteArray(Charsets.UTF_8).size - 2
        }
        if (size + cost > budget) {
            chunks.add(payload.substring(start, cursor))
            require(chunks.size < MAX_PACKETS) { "Message needs too many packets" }
            start = cursor
            size = 0
        }
        size += cost
        cursor = end
    }
    chunks.add(payload.substring(start))
    return chunks
}
