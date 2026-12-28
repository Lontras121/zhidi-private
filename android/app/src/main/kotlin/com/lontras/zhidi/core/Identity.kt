package com.lontras.zhidi.core

import computer.iroh.EndpointId
import computer.iroh.SecretKey
import computer.iroh.Signature
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

const val OWN = "zhidi:1:"
const val FRIEND = "zhidi:f1:"
private val random = SecureRandom()
fun bytes(n: Int) = ByteArray(n).also(random::nextBytes)
fun ByteArray.b64(): String = Base64.getUrlEncoder().withoutPadding().encodeToString(this)
fun String.un64(): ByteArray = Base64.getUrlDecoder().decode(this)
fun ByteArray.hex(): String = joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }
fun ByteArray.sha(): ByteArray = MessageDigest.getInstance("SHA-256").digest(this)
fun ByteArray.mac(label: String): ByteArray = Mac.getInstance("HmacSHA256").run {
    init(SecretKeySpec(this@mac, "HmacSHA256"))
    doFinal(label.toByteArray())
}
fun json(vararg pairs: Pair<String, Any?>) = JSONObject().apply { pairs.forEach { put(it.first, it.second) } }

private val validId = Regex("[0-9a-f]{64}")
private fun checkedName(raw: String) = raw.trim().also {
    require(it.codePointCount(0, it.length) in 1..24 && !Regex("[\\p{Cc}\\p{Cf}]").containsMatchIn(it)) { "昵称需为 1 至 24 个可见字符" }
}

data class Contact(val id: String, val name: String) {
    init { require(validId.matches(id)) }
    fun info() = json("id" to id, "name" to name)
}

private fun proof(role: String, token: String, host: String, device: String, name: String) =
    listOf("zhidi/contact/1", role, token, host, device, name).joinToString("\n").toByteArray()

class Account(val name: String, private val seed: ByteArray) {
    private val key = SecretKey.fromBytes(seed)
    val id = key.`public`().toString()
    fun stored() = json("name" to name, "seed" to seed.b64())
    fun recovery() = "ZD1-" + (seed + seed.sha().copyOf(4)).b64()
    fun card(role: String, token: String, host: String, device: String): JSONObject {
        val signature = key.sign(proof(role, token, host, device, name)).toBytes()
        return json("id" to id, "name" to name, "sig" to signature.b64())
    }
    companion object {
        fun create(name: String, code: String = ""): Account {
            if (code.isBlank()) return Account(checkedName(name), SecretKey.generate().toBytes())
            val raw = code.trim()
            val body = runCatching { raw.removePrefix("ZD1-").un64() }.getOrDefault(byteArrayOf())
            require(raw.startsWith("ZD1-") && body.size == 36 &&
                body.copyOf(32).sha().copyOf(4).contentEquals(body.copyOfRange(32,36))) { "个人恢复码格式有误" }
            return Account(checkedName(name), body.copyOf(32))
        }
        fun verify(card: JSONObject, role: String, token: String, host: String, device: String): Contact {
            val owner = Contact(card.getString("id"), checkedName(card.getString("name")))
            EndpointId.fromString(owner.id).verify(proof(role,token,host,device,owner.name),
                Signature.fromBytes(card.getString("sig").un64()))
            return owner
        }
    }
}

internal fun localAddress(value: String): Boolean {
    val s = value.trim()
    if (s.startsWith("[")) {
        val end = s.indexOf("]:")
        if (end <= 1) return false
        val port = s.substring(end + 2).toIntOrNull() ?: return false
        val host = s.substring(1, end).lowercase()
        return port in 1..65535 && host.contains(":") &&
            host != "::1" && host != "::" && !host.startsWith("fe80:") && !host.startsWith("ff")
    }
    val port = s.substringAfterLast(':').toIntOrNull() ?: return false
    val ip = s.substringBefore(':').split('.').map { it.toIntOrNull() ?: return false }
    return port in 1..65535 && ip.size == 4 && ip.all { it in 0..255 } &&
        ip[0] != 127 && ip[0] != 0 && !(ip[0] == 169 && ip[1] == 254) &&
        !(ip[0] == 198 && (ip[1] == 18 || ip[1] == 19)) && ip[0] !in 224..255
}
private fun relayAddress(url: String) = runCatching {
    val uri = URI(url)
    val host = uri.host.lowercase().trimEnd('.')
    url.takeIf { uri.scheme == "https" && uri.userInfo == null &&
        listOf(".iroh.link",".iroh.computer",".iroh.network",".n0.dev",".n0.computer").any(host::endsWith) }
}.getOrNull()

data class Peer(val id: String, val name: String, val ips: List<String>, val relay: String?,
                val platform: String, val key: String = "", val contact: Contact? = null) {
    init { require(validId.matches(id)) { "设备编号异常" } }
    val displayName get() = contact?.name ?: name
    fun publicInfo() = json("id" to id, "name" to name, "ips" to JSONArray(ips),
        "relay" to (relay ?: ""), "platform" to platform)
    fun stored() = publicInfo().put("key",key).put("contact",contact?.info())
    companion object {
        fun parse(data: JSONObject, saved: Boolean = false): Peer {
            val entries = data.optJSONArray("ips") ?: JSONArray()
            val ips = (0 until minOf(entries.length(),8)).map { entries.getString(it) }.filter(::localAddress)
            val friend = if (saved) data.optJSONObject("contact")?.let { Contact(it.getString("id"),it.getString("name")) } else null
            val kind = if(data.optBoolean("rtc")) "windows" else data.optString("platform","")
            return Peer(data.getString("id"), data.optString("name","设备").filterNot(Char::isISOControl).take(36),
                ips, relayAddress(data.optString("relay")), kind, if (saved) data.getString("key") else "", friend)
        }
    }
}

class Profile(val key: ByteArray, val name: String, val account: Account?, val peers: List<Peer>) {
    fun encode() = json("key" to key.b64(), "name" to name, "account" to account?.stored(),
        "peers" to JSONArray(peers.map(Peer::stored))).toString()
    companion object {
        fun new(name: String) = Profile(SecretKey.generate().toBytes(),name,null,emptyList())
        fun read(text: String): Profile {
            val data = JSONObject(text)
            val account = data.optJSONObject("account")?.let { Account(it.getString("name"), it.getString("seed").un64()) }
            val list = data.getJSONArray("peers")
            return Profile(data.getString("key").un64(),data.getString("name"),account,
                (0 until list.length()).map { Peer.parse(list.getJSONObject(it), true) })
        }
    }
}
