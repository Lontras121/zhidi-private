package com.lontras.zhidi.core

import computer.iroh.BiStream
import computer.iroh.Connection
import computer.iroh.Endpoint
import computer.iroh.EndpointAddr
import computer.iroh.EndpointId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.nio.ByteBuffer

val alpn = "zhidi/file/1".toByteArray()

interface Wire {
    val route: String
    suspend fun write(data: ByteArray)
    suspend fun read(n: Int): ByteArray
    suspend fun finish()
    suspend fun received() {}
    fun close() {}

    suspend fun exact(n: Int): ByteArray {
        val bytes = ByteArray(n)
        var at = 0
        while (at < n) {
            val chunk = read(n-at)
            require(chunk.isNotEmpty() && chunk.size <= n-at) { "连接已结束" }
            chunk.copyInto(bytes, at)
            at += chunk.size
        }
        return bytes
    }
    suspend fun packet(data: JSONObject) {
        val raw = data.toString().toByteArray()
        require(raw.size in 1..16384)
        write(ByteBuffer.allocate(4+raw.size).putInt(raw.size).put(raw).array())
    }
    suspend fun message(): JSONObject = withTimeout(75000) {
        val length = ByteBuffer.wrap(exact(4)).int
        require(length in 1..16384) { "消息大小不匹配" }
        val msg = JSONObject(String(exact(length), Charsets.UTF_8))
        require(!msg.has("error")) { msg.optString("error").take(96) }
        msg
    }
}

class Direct(private val conn: Connection, stream: BiStream) : Wire {
    private val tx = stream.send()
    private val rx = stream.recv()
    override val route get() = if(conn.paths().any { it.isSelected && it.isRelay }) "中继" else "直连"
    override suspend fun read(n: Int) = withTimeout(70000) { rx.read(n.toUInt()) }
    override suspend fun write(data: ByteArray) = withTimeout(65000) { tx.writeAll(data) }
    override suspend fun finish() = tx.finish()
    override suspend fun received() { withTimeoutOrNull(4500) { tx.stopped() } }
    override fun close() { conn.close(0L,byteArrayOf()) }
}

suspend fun connect(ep: Endpoint, peer: Peer): Wire {
    val id = EndpointId.fromString(peer.id)
    val conn = try {
        withTimeoutOrNull(6500) { ep.connect(EndpointAddr(id,peer.relay,peer.ips), alpn) }
    } catch (cancel: CancellationException) { throw cancel }
      catch (_: Exception) { null }
    if (conn==null) return Relay(peer.key.un64(),peer.id)
    try {
        require(conn.remoteId().toString()==peer.id)
        return Direct(conn, withTimeout(12000) { conn.openBi() })
    } catch (error: Throwable) {
        conn.close(0L,byteArrayOf())
        throw error
    }
}
