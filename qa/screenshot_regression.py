#!/usr/bin/env python3
"""Execute the screenshot function on JVM with a fake Android resolver (not actual Android)."""
from pathlib import Path
import subprocess, tempfile, sys
root = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'native/android/app/src/main/kotlin/com/flexplayer/flexplayer/MainActivity.kt'
s=source.read_text()
fn=s[s.index('    private fun saveImage('):s.index('\n    companion object')].replace('private fun saveImage','fun saveImage')
stubs=r'''
import java.io.File
import java.io.ByteArrayOutputStream
import java.io.OutputStream
object Build { object VERSION { var SDK_INT=29 }; object VERSION_CODES { const val Q=29 } }
object Environment { const val DIRECTORY_PICTURES="Pictures" }
object MediaStore { object Images { object Media {
  const val DISPLAY_NAME="name"; const val MIME_TYPE="mime"; const val RELATIVE_PATH="path"
  const val IS_PENDING="pending"; const val EXTERNAL_CONTENT_URI="images"
} } }
class ContentValues { val data=mutableMapOf<String,Any>(); fun put(key:String,value:String) { data[key]=value }; fun put(key:String,value:Int) { data[key]=value } }
class Resolver {
  var mode="ok"; var inserted=false; var deleted=false; var published=false; var initiallyPending=false
  val bytes=ByteArrayOutputStream()
  fun insert(collection:String, values:ContentValues):String? { if(mode=="insertFail") return null; inserted=true; initiallyPending=values.data["pending"]==1; return "image/1" }
  fun openOutputStream(uri:String):OutputStream? = when(mode) {
    "nullStream" -> null
    "writeFail" -> object:OutputStream() { override fun write(b:Int) { throw java.io.IOException("disk full") } }
    else -> bytes
  }
  fun update(uri:String, values:ContentValues, selection:String?, args:Array<String>?):Int { if(mode=="publishFail") return 0; published=values.data["pending"]==0; return 1 }
  fun delete(uri:String, selection:String?, args:Array<String>?):Int { deleted=true; return 1 }
}
class Harness(val filesDir:File) {
  val contentResolver=Resolver()
  fun getExternalFilesDir(kind:String):File? = null
'''
tests=r'''
}
fun main() {
  var failures=0
  val tmp=java.nio.file.Files.createTempDirectory("flexplayer").toFile()
  fun check(name:String, ok:Boolean) { println((if(ok) "PASS " else "FAIL ")+name); if(!ok) failures++ }
  try {
    // A real 1x1 PNG: saveImage rejects bytes that are not a PNG image.
    val payload=java.util.Base64.getDecoder().decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==")
    Build.VERSION.SDK_INT=29
    val ok=Harness(tmp)
    check("Android 29+ writes bytes", ok.saveImage(payload,"FlexPlayer-1.png").endsWith("FlexPlayer-1.png") && ok.contentResolver.bytes.toByteArray().contentEquals(payload))
    check("Android 29+ pending then publish", ok.contentResolver.initiallyPending && ok.contentResolver.published)
    for (mode in listOf("nullStream","writeFail","publishFail","insertFail")) {
      val h=Harness(tmp); h.contentResolver.mode=mode
      val result=runCatching { h.saveImage(payload,"FlexPlayer-2.png") }
      check("$mode reports failure", result.isFailure)
      check("$mode rolls back if inserted", !h.contentResolver.inserted || h.contentResolver.deleted)
    }
    Build.VERSION.SDK_INT=28
    val older=Harness(tmp)
    val file=File(older.saveImage(payload,"FlexPlayer-3.png"))
    check("Android 24-28 private file", file.readBytes().contentEquals(payload) && file.parentFile==tmp)
    check("reject invalid filename", runCatching { older.saveImage(payload,"../bad.png") }.isFailure)
    val again=File(older.saveImage(payload,"FlexPlayer-3.png"))
    check("Android 24-28 same name keeps both files", again.path!=file.path && file.exists() && again.name=="FlexPlayer-3_2.png")
    check("reject non-PNG bytes", runCatching { older.saveImage(byteArrayOf(1,2,3),"FlexPlayer-4.png") }.isFailure && !File(tmp,"FlexPlayer-4.png").exists())
  } finally { tmp.deleteRecursively() }
  if(failures>0) kotlin.system.exitProcess(1)
}
'''
with tempfile.TemporaryDirectory() as temp:
    p=Path(temp)/'Test.kt'; p.write_text(stubs+fn+tests)
    jar=Path(temp)/'test.jar'
    proc=subprocess.run(['kotlinc',str(p),'-nowarn','-include-runtime','-d',str(jar)],capture_output=True,text=True)
    if proc.returncode:
        print(proc.stderr); sys.exit(proc.returncode)
    sys.exit(subprocess.run(['java','-jar',str(jar)]).returncode)
