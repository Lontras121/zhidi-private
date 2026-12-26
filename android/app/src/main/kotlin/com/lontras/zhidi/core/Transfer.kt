package com.lontras.zhidi.core

import java.io.Closeable
import java.io.InputStream
import java.security.MessageDigest

private const val BLOCK = 256 * 1024

data class Item(val name: String, val size: Long, val open: () -> InputStream)
typealias Progress = (String, Long, Long, String) -> Unit

interface PendingFile : Closeable {
    val offset: Long
    fun prefix(): InputStream
    fun append(data: ByteArray)
    fun reset()
    fun commit(): String
}

fun checkFile(name: String, size: Long) {
    require(name.isNotBlank() && name.length<=220 && name.last() !in ". " &&
        name.none { it in "<>:\"/\\|?*" || it.isISOControl() || Character.getType(it)==Character.FORMAT.toInt() })
        { "文件名包含特殊字符或过长" }
    require(size in 0 until (1L shl 52)) { "无法读取文件大小" }
}

object Transfer {
    suspend fun send(link: Wire, item: Item, update: Progress) {
        val (name,size,open) = item
        checkFile(name,size)
        link.packet(json("op" to "send","name" to name,"size" to size))
        val reply = link.message()
        val skip = reply.getLong("offset")
        require(skip in 0..size)
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(BLOCK)
        open().use { src ->
            var done = 0L
            while (done < size) {
                val n = src.read(buffer,0,minOf(BLOCK.toLong(),size-done).toInt())
                require(n>0) { "原文件已变更" }
                digest.update(buffer,0,n)
                if (done+n>skip) {
                    val first = maxOf(0L,skip-done).toInt()
                    link.write(if (first==0 && n==BLOCK) buffer else buffer.copyOfRange(first,n))
                }
                done+=n
                update(name,maxOf(done,skip),size,link.route)
            }
            require(src.read()==-1) { "原文件已变更" }
        }
        val sum = digest.digest().hex()
        link.packet(json("sha256" to sum, "challenge" to reply.getString("challenge")))
        link.finish()
        val receipt = link.message()
        require(receipt.optBoolean("ok") && receipt.optString("sha256")==sum) { "未收到完整校验结果" }
    }

    suspend fun receive(link: Wire, file: PendingFile, name: String, size: Long, update: Progress): String {
        val digest = MessageDigest.getInstance("SHA-256")
        var done = file.offset
        require(done in 0..size) { "续传文件大小异常" }
        val challenge = bytes(16).hex()
        link.packet(json("offset" to done,"challenge" to challenge))
        if (done>0) file.prefix().use { src ->
            val buffer = ByteArray(BLOCK)
            var left = done
            while(left>0) {
                val n = src.read(buffer,0,minOf(BLOCK.toLong(),left).toInt())
                require(n>0) { "续传文件已变更" }
                digest.update(buffer,0,n)
                left-=n
            }
        }
        while(done<size) {
            val chunk = link.read(minOf(BLOCK.toLong(),size-done).toInt())
            require(chunk.isNotEmpty() && chunk.size<=size-done) { "传输中断，重新发送可续传" }
            file.append(chunk)
            digest.update(chunk)
            done+=chunk.size
            update(name,done,size,link.route)
        }
        val trailer = link.message()
        val sum = digest.digest().hex()
        if (trailer.optString("challenge")!=challenge || trailer.optString("sha256")!=sum) {
            file.reset()
            throw IllegalStateException("内容校验不一致，请重新发送")
        }
        val stored = file.commit()
        link.packet(json("ok" to true,"sha256" to sum,"name" to stored))
        link.finish()
        link.received()
        return stored
    }
}
