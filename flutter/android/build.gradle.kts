allprojects {
    repositories {
        google()
        maven {
            url = uri("https://maven-central.storage-download.googleapis.com/maven2/")
        }
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    // Several pub plugins (e.g. super_native_extensions / irondash_engine_context)
    // still hardcode compileSdkVersion 31, while their AndroidX dependencies and
    // the Flutter app compile against SDK 36. Raise every Android module to the
    // app's compile SDK after its own build script has run.
    afterEvaluate {
        val android = extensions.findByName("android")
        if (android != null) {
            val setter = android.javaClass.methods.firstOrNull {
                it.name == "setCompileSdkVersion" &&
                    it.parameterCount == 1 &&
                    (it.parameterTypes[0] == Int::class.javaPrimitiveType ||
                        it.parameterTypes[0] == Int::class.javaObjectType)
            } ?: android.javaClass.methods.firstOrNull {
                it.name == "setCompileSdk" &&
                    it.parameterCount == 1 &&
                    (it.parameterTypes[0] == Int::class.javaPrimitiveType ||
                        it.parameterTypes[0] == Int::class.javaObjectType)
            }
            setter?.invoke(android, 36)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

// Older CargoKit copies bundled with pub plugins (irondash_engine_context,
// super_native_extensions) still call Project.exec, which was removed in
// Gradle 9. Replace those task actions with an equivalent ProcessBuilder
// implementation while leaving the already-fixed local rust_builder plugin
// (which injects ExecOperations) untouched.
gradle.projectsEvaluated {
    allprojects {
        val proj = this
        tasks.matching { it.name.startsWith("cargokitCargoBuild") }.configureEach {
            val task = this
            if ((task as Any).javaClass.methods.none { it.name == "getExecOperations" }) {
                task.actions = mutableListOf<Action<in Task>>(Action<Task> {
                    val t = this
                    fun prop(name: String): Any? {
                        val getter = "get" + name.replaceFirstChar { it.uppercase() }
                        var cls: Class<*>? = (t as Any).javaClass
                        while (cls != null) {
                            try {
                                val method = cls.getDeclaredMethod(getter)
                                method.isAccessible = true
                                return method.invoke(t)
                            } catch (_: NoSuchMethodException) {
                                cls = cls.superclass
                            }
                        }
                        throw GradleException("Missing CargoKit property $name on ${(t as Any).javaClass.name}")
                    }

                    val buildMode = prop("buildMode") as String
                    val buildDir = prop("buildDir") as String
                    val outputDir = prop("outputDir") as String
                    val ndkVersion = prop("ndkVersion") as String
                    val sdkDirectory = prop("sdkDirectory") as String
                    val compileSdkVersion = prop("compileSdkVersion")
                    val minSdkVersion = prop("minSdkVersion")
                    val pluginFile = prop("pluginFile") as String
                    val targetPlatforms = (prop("targetPlatforms") as List<*>).joinToString(",")
                    val projectDir = proj.projectDir
                    val cargokit = proj.extensions.findByName("cargokit")
                        ?: throw GradleException("Missing cargokit extension")
                    val cargokitClass = (cargokit as Any).javaClass
                    val manifestDirRel = cargokitClass.methods
                        .first { it.name == "getManifestDir" }
                        .invoke(cargokit) as? String
                        ?: throw GradleException("Property 'manifestDir' must be set on cargokit extension")
                    val libname = cargokitClass.methods
                        .first { it.name == "getLibname" }
                        .invoke(cargokit) as? String
                    if (libname == null) {
                        throw GradleException("Property 'libname' must be set on cargokit extension")
                    }
                    val isWindows = System.getProperty("os.name").lowercase().contains("windows")
                    val executableName = if (isWindows) "run_build_tool.cmd" else "run_build_tool.sh"
                    val script = File(File(pluginFile).parentFile, "../$executableName")
                    val manifestDir = File(projectDir, manifestDirRel)
                    val rootProjectDir = proj.rootProject.projectDir

                    fun runProcess(builder: ProcessBuilder, what: String) {
                        builder.directory(projectDir)
                        builder.inheritIO()
                        val exit = builder.start().waitFor()
                        if (exit != 0) {
                            throw GradleException("$what failed with exit code $exit")
                        }
                    }
                    if (!isWindows) {
                        runProcess(ProcessBuilder("chmod", "+x", script.path), "chmod CargoKit script")
                    }
                    val builder = ProcessBuilder(script.path, "build-gradle")
                    val env = builder.environment()
                    env["CARGOKIT_ROOT_PROJECT_DIR"] = rootProjectDir.path
                    env["CARGOKIT_TOOL_TEMP_DIR"] = "$buildDir/build_tool"
                    env["CARGOKIT_MANIFEST_DIR"] = manifestDir.path
                    env["CARGOKIT_CONFIGURATION"] = buildMode
                    env["CARGOKIT_TARGET_TEMP_DIR"] = buildDir
                    env["CARGOKIT_OUTPUT_DIR"] = outputDir
                    env["CARGOKIT_NDK_VERSION"] = ndkVersion
                    env["CARGOKIT_SDK_DIR"] = sdkDirectory
                    env["CARGOKIT_COMPILE_SDK_VERSION"] = compileSdkVersion.toString()
                    env["CARGOKIT_MIN_SDK_VERSION"] = minSdkVersion.toString()
                    env["CARGOKIT_TARGET_PLATFORMS"] = targetPlatforms
                    env["CARGOKIT_JAVA_HOME"] = System.getProperty("java.home")
                    runProcess(builder, "CargoKit build")
                })
            }
        }
    }
}
