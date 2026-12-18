// Pure Kotlin port of FWordCore (Packages/FWordCore): model, theory, generator, fretboard mapping,
// validation, editing, notation layout, synthesis, exporters and audio transcription.
// No Android dependencies, so it is tested on the JVM.
plugins {
    id("org.jetbrains.kotlin.jvm")
    id("org.jetbrains.kotlin.plugin.serialization")
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

// The basic-pitch weights are shared with the Swift package (one copy in the repository).
sourceSets { main { resources.srcDir("../../Packages/FWordCore/Sources/FWordCore/Resources") } }

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")
    testImplementation(kotlin("test"))
    testImplementation("junit:junit:4.13.2")
}

tasks.test {
    useJUnit()
    testLogging { events("passed", "failed"); showStandardStreams = false; exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
}
