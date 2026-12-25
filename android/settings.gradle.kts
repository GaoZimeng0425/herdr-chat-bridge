pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "HerdrChat"
include(":app")

// 挑地址、重连、换网、配对码：几个应用共用的私有库，git submodule。目录空着就先跑 git submodule update --init
includeBuild("../remote-link/android")
