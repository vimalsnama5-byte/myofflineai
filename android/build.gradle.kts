allprojects {
    repositories {
        google()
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
// Some plugins (thermion_flutter) still compile against API 33, but the
// androidx libraries they now pull in (e.g. exifinterface 1.4.1) require
// API 34+, which fails the AAR metadata check. Compile every Android
// plugin against API 36 like the app. compileSdk only picks the API the
// code is compiled against; minSdk/targetSdk (which phones run the app)
// are unchanged. Reflection keeps this independent of the AGP DSL version.
subprojects {
    afterEvaluate {
        val android = extensions.findByName("android") ?: return@afterEvaluate
        val methods = android.javaClass.methods
        val legacy = methods.firstOrNull {
            it.name == "compileSdkVersion" &&
                it.parameterTypes.size == 1 &&
                it.parameterTypes[0] == Int::class.javaPrimitiveType
        }
        if (legacy != null) {
            legacy.invoke(android, 36)
        } else {
            methods.firstOrNull { it.name == "setCompileSdk" && it.parameterTypes.size == 1 }
                ?.invoke(android, 36)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
