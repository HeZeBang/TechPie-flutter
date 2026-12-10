package club.geekpie.techpie.integrations.xiaomi

import java.lang.reflect.Method
import java.lang.reflect.Modifier

/** Reflection is confined here because MIUI exposes no public form-factor API. */
internal class XiaomiMultiDisplayProbe(private val displayType: Class<*>?) {
    private val flipMethod = findFlag("isFlipDevice")
    private val rearMethod = findFlag("isRearDevice")

    fun isMiuiOrHyperOs(): Boolean = displayType != null

    fun isFlipDevice(): Boolean = invoke(flipMethod)

    fun isRearDevice(): Boolean = invoke(rearMethod)

    private fun findFlag(name: String): Method? = try {
        displayType?.getMethod(name)?.takeIf { method ->
            Modifier.isStatic(method.modifiers) &&
                (method.returnType == Boolean::class.javaPrimitiveType ||
                    method.returnType == Boolean::class.javaObjectType)
        }
    } catch (_: ReflectiveOperationException) {
        null
    } catch (_: SecurityException) {
        null
    } catch (_: LinkageError) {
        null
    }

    private fun invoke(method: Method?): Boolean = try {
        method?.invoke(null) as? Boolean ?: false
    } catch (_: ReflectiveOperationException) {
        false
    } catch (_: SecurityException) {
        false
    } catch (_: LinkageError) {
        false
    }

    companion object {
        val system by lazy {
            val type = try {
                Class.forName("miui.util.MiuiMultiDisplayTypeInfo")
            } catch (_: ReflectiveOperationException) {
                null
            } catch (_: SecurityException) {
                null
            } catch (_: LinkageError) {
                null
            }
            XiaomiMultiDisplayProbe(type)
        }
    }
}
