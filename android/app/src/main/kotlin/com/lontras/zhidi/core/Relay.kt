package com.lontras.zhidi.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeout
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

private const val PAGE = 2 * 1024 * 1024
private const val LIMIT = PAGE + 524288
private const val CODE_LABEL = "zhidi/desktop-invite/1"
private const val LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
private val client = OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
    .connectTimeout(7,TimeUnit.SECONDS).readTimeout(110,TimeUnit.SECONDS).build()

private suspend fun request(url: String, body: ByteArray?): ByteArray = suspendCancellableCoroutine { result ->
    val request = Request.Builder().url(url).header("Cache-Control","no-store")
    if (body != null) request.post(body.toRequestBody())
    val call = client.newCall(request.build())
    result.invokeOnCancellation { call.cancel() }
    call.enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) { result.resumeWithException(e) }
        override fun onResponse(call: Call, response: Response) {
            try {
                response.use {
                    if (it.code!=200) throw IOException("relay ${it.code}")
                    val input = it.body!!.source()
                    if (input.request(LIMIT+1L)) throw IOException("packet too large")
                    result.resume(input.readByteArray())
                }
            } catch (e: Exception) { result.resumeWithException(e) }
        }
    })
}

private const val DEFAULT_RELAY = "https://ppng.io/zd-"
@Volatile var relayBase: String = DEFAULT_RELAY
    private set

fun setRelay(custom: String?) {
    val s = custom?.trim()?.trimEnd('/').orEmpty()
    relayBase = if (s.startsWith("https://") && s.length > 8) {
        if (s.endsWith("/zd-")) s else "$s/zd-"
    } else DEFAULT_RELAY
}

// The path is derived from a shared secret; no key or file name is placed in a URL.
private suspend fun exchangeOnce(base: String, key: ByteArray, label: String, plain: ByteArray?, seconds: Int, maxAttempts: Int): ByteArray {
    require(key.size==32)
    val url = base+key.mac(label).hex()
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    val secret = SecretKeySpec(key,"AES")
    val post = plain?.let {
        val nonce = bytes(12)
        cipher.init(Cipher.ENCRYPT_MODE,secret,GCMParameterSpec(128,nonce))
        cipher.updateAAD(label.toByteArray())
        nonce + cipher.doFinal(it)
    }
    val data = withTimeout(seconds*1000L) {
        var attempt = 0
        while (true) {
            try { return@withTimeout request(url,post) }
            catch (e: IOException) { if (++attempt>=maxAttempts) throw e; delay(400L*attempt) }
        }
        @Suppress("UNREACHABLE_CODE")
        byteArrayOf()
    }
    if (post!=null) return byteArrayOf()
    require(data.size in 28..LIMIT)
    cipher.init(Cipher.DECRYPT_MODE,secret,GCMParameterSpec(128,data,0,12))
    cipher.updateAAD(label.toByteArray())
    return cipher.doFinal(data,12,data.size-12)
}

private suspend fun exchange(key: ByteArray, label: String, plain: ByteArray? = null, seconds: Int=55): ByteArray {
    val primary = relayBase
    if (primary == DEFAULT_RELAY) return exchangeOnce(DEFAULT_RELAY, key, label, plain, seconds, 4)
    return try {
        exchangeOnce(primary, key, label, plain, if (plain != null) minOf(seconds, 12) else seconds, 2)
    } catch (_: IOException) {
        exchangeOnce(DEFAULT_RELAY, key, label, plain, seconds, 4)
    }
}

object Codes {
    fun generate() = bytes(12).map { LETTERS[it.toInt() and 31] }.chunked(4).joinToString("-") { it.joinToString("") }
    private fun key(code: String): ByteArray {
        val compact = code.uppercase().filterNot { it.isWhitespace() || it=='-' }
        require(compact.length==12 && compact.all { it in LETTERS }) { "请输入 12 位短码" }
        return "$CODE_LABEL/$compact".toByteArray().sha()
    }
    suspend fun fetch(code: String): String = String(exchange(key(code),CODE_LABEL,seconds=23),Charsets.UTF_8)
    suspend fun offer(code: String, ticket: String) {
        val key = key(code)
        while (true) {
            try { exchange(key,CODE_LABEL,ticket.toByteArray()); return }
            catch (e: kotlinx.coroutines.TimeoutCancellationException) { delay(500) }
            catch (e: CancellationException) { throw e }
            catch (_: IOException) { delay(1800) }
        }
    }
}

class Relay(private val key: ByteArray, private val dest: String, private val sid: ByteArray=bytes(16),
            first: ByteArray?=null) : Wire {
    val requestId = sid.hex()
    private val server = first!=null
    private var tx = if(server) 0 else -1
    private var rx = 0
    private val out = ByteArrayOutputStream()
    private var input = first ?: byteArrayOf()
    private var position = 0
    override val route = "加密转发"
    override suspend fun write(data: ByteArray) {
        out.write(data)
        if (out.size()>=PAGE) finish()
    }
    override suspend fun finish() {
        if (out.size()==0) return
        val header = tx<0
        val name = if (header) "in/$dest" else requestId+(if(server) "/b/" else "/a/")+tx
        val plain = if (header) sid+out.toByteArray() else out.toByteArray()
        out.reset()
        tx++
        exchange(key,name,plain,if (header) 18 else 55)
    }
    override suspend fun read(n: Int): ByteArray {
        finish()
        if (position>=input.size) {
            val name = requestId+(if(server) "/a/" else "/b/")+rx++
            input = exchange(key,name,seconds=58)
            position = 0
            require(input.isNotEmpty())
        }
        val start = position
        position = minOf(start+n,input.size)
        return input.copyOfRange(start,position)
    }
    companion object {
        suspend fun listen(key: ByteArray, id: String): Relay {
            val first = exchange(key,"in/$id",seconds=105)
            require(first.size in 20..17000)
            return Relay(key,id,first.copyOf(16),first.copyOfRange(16,first.size))
        }
    }
}
