package com.lontras.zhidi.test

import com.lontras.zhidi.core.*
import kotlinx.coroutines.*
import java.io.File
import java.io.RandomAccessFile
import kotlin.system.exitProcess

private class Target(val file: File):PendingFile {
    private val fd=RandomAccessFile(file,"rw")
    override val offset=fd.length()
    init { fd.seek(offset) }
    override fun prefix()=file.inputStream()
    override fun append(data: ByteArray) = fd.write(data)
    override fun reset()=fd.setLength(0)
    override fun commit():String { fd.fd.sync();return file.name }
    override fun close()=fd.close()
}

fun main(args: Array<String>) {
    val directory=File(args[0]).canonicalFile
    val ack=CompletableDeferred<String>()
    val peerReady=CompletableDeferred<Peer>()
    val friend=args.contains("friend")
    val leave=CoroutineScope(Dispatchers.IO+SupervisorJob())
    val observer=object:Events {
        override fun store(profile: Profile) { check(Profile.read(profile.encode()).peers==profile.peers) }
        override fun paired(peer: Peer) { peerReady.complete(peer) }
        override fun status(message: String) { if(message.startsWith("已保存")) ack.complete(message) }
        override fun progress(name: String,bytes: Long,total: Long,route: String) {}
        override suspend fun approve(contact: Contact,file: String?,size: Long)=friend
        override fun pendingFile(peer: Peer,name: String,size: Long):PendingFile {
            require(name=="返回样本.bin")
            return Target(File(directory,name))
        }
    }
    runBlocking {
        val engine=Engine(leave,Profile.new("Android QA"),observer)
        engine.start()
        try {
            if (friend) {
                engine.createAccount("安卓测试","")
                val entry=engine.profile.account!!
                check(Account.create("测试",entry.recovery()).id==entry.id)
            }
            if (args.contains("host")) println("INVITE "+engine.invite(friend).ticket)
            else engine.join(requireNotNull(readLine()),friend)
            val pc=withTimeout(85000){peerReady.await()}
            check((pc.contact!=null)==friend)
            println("READY")
            val source=File(directory,"安卓样本.bin")
            engine.send(pc,Item(source.name,source.length(),source::inputStream))
            println("SENT")
            withTimeout(135000){ack.await()}
            println("RECEIVED")
        } finally { engine.close();leave.cancel() }
    }
    exitProcess(0)
}
