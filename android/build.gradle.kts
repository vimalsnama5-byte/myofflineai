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
// thermion_flutter 0.5.0 ships with compileSdk 33, but its AndroidX
// dependencies need 34+ (checkReleaseAarMetadata fails on a clean pub
// cache, e.g. in CI). Raise it here instead of editing the pub cache.
subprojects {
    if (project.name == "thermion_flutter") {
        project.afterEvaluate {
            val android = project.extensions.findByName("android") ?: return@afterEvaluate
            android.javaClass
                .getMethod("compileSdkVersion", Int::class.javaPrimitiveType)
                .invoke(android, 36)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
