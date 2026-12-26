package com.lontras.zhidi

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import com.lontras.zhidi.core.*
import java.io.File
import java.io.InputStream
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class LocalStore(context: Context) {
    private val file=AtomicFile(File(context.noBackupFilesDir,"profile.v1"))
    private val secret: SecretKey by lazy {
        val alias="com.lontras.zhidi.profile"
        val store=KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias,null) as? SecretKey) ?: KeyGenerator.getInstance("AES","AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setKeySize(256)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }
    fun load(): Profile {
        if (!file.baseFile.exists()) return Profile.new("Android · "+android.os.Build.MODEL.take(24)).also(::store)
        val data=file.readFully()
        val cipher=Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE,secret,GCMParameterSpec(128,data,0,12))
        return Profile.read(String(cipher.doFinal(data,12,data.size-12),Charsets.UTF_8))
    }
    fun store(profile: Profile) {
        val cipher=Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,secret)
        val data=cipher.iv + cipher.doFinal(profile.encode().toByteArray())
        val stream=file.startWrite()
        try { stream.write(data); file.finishWrite(stream) }
        catch (e: Exception) { file.failWrite(stream); throw e }
    }
}

fun Context.sharedItem(uri: Uri): Item {
    require(uri.scheme=="content") { "请从原应用通过分享菜单选择文件" }
    val columns=arrayOf(OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE)
    var name="文件"
    var size=-1L
    contentResolver.query(uri,columns,null,null,null)?.use {
        if (it.moveToFirst()) {
            val title=it.getColumnIndex(columns[0])
            val count=it.getColumnIndex(columns[1])
            if(title>=0) name=it.getString(title) ?: name
            if(count>=0 && !it.isNull(count)) size=it.getLong(count)
        }
    }
    fun open()=requireNotNull(contentResolver.openInputStream(uri)) { "原应用未授予读取权限" }
    if(size<0) size=open().use { source ->
        val block=ByteArray(256*1024)
        var n=0L
        while(true) {
            val count=source.read(block)
            if(count<0) break
            n+=count
        }
        n
    }
    checkFile(name,size)
    return Item(name,size,::open)
}

// An unfinished row stays pending in Downloads. A retry resumes the same file, with no staging copy.
class Download(context: Context,peer: Peer,private val name: String,size: Long) : PendingFile {
    private val resolver=context.contentResolver
    private val journal=context.getSharedPreferences("pending",Context.MODE_PRIVATE)
    private val id="${peer.id}|$name|$size".toByteArray().sha().hex()
    private val uri: Uri
    private val output: ParcelFileDescriptor.AutoCloseOutputStream
    override val offset: Long
    init {
        val previous=journal.getString(id,null)?.let(Uri::parse)?.takeIf { old ->
            runCatching {
                resolver.query(old,arrayOf(MediaStore.MediaColumns.IS_PENDING),null,null,null)?.use {
                    it.moveToFirst() && it.getInt(0)==1
                }==true
            }.getOrDefault(false)
        }
        uri=previous ?: create()
        val fd=requireNotNull(resolver.openFileDescriptor(uri,"rw"))
        output=ParcelFileDescriptor.AutoCloseOutputStream(fd)
        try {
            offset=output.channel.size()
            require(offset in 0..size) { "续传位置无效" }
            val usable=StatFs(Environment.getExternalStorageDirectory().absolutePath).availableBytes
            require(usable>=size-offset+8*1024*1024) { "下载目录空间不足" }
            output.channel.position(offset)
        } catch (e:Exception) { output.close();throw e }
    }
    private fun create():Uri {
        val values=ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME,name)
            put(MediaStore.MediaColumns.RELATIVE_PATH,Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.MediaColumns.IS_PENDING,1)
        }
        val uri=requireNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI,values))
        check(journal.edit().putString(id,uri.toString()).commit())
        return uri
    }
    override fun prefix():InputStream=requireNotNull(resolver.openInputStream(uri))
    override fun append(data: ByteArray)=output.write(data)
    override fun reset() { output.channel.truncate(0) }
    override fun commit():String {
        output.flush()
        output.fd.sync()
        output.close()
        val values=ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING,0) }
        check(resolver.update(uri,values,null,null)==1)
        journal.edit().remove(id).apply()
        return resolver.query(uri,arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)?.use {
            if(it.moveToFirst()) it.getString(0) else name
        } ?: name
    }
    override fun close()=output.close()
}
