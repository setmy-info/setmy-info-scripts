#!/usr/bin/env groovy
import org.openqa.selenium.By
import org.openqa.selenium.UnexpectedAlertBehaviour
import org.openqa.selenium.WebDriver
import org.openqa.selenium.firefox.FirefoxDriver
import org.openqa.selenium.firefox.FirefoxOptions
import org.openqa.selenium.firefox.FirefoxProfile
import picocli.CommandLine
import picocli.CommandLine.Option

import static java.util.Objects.requireNonNull

@Grab(group = 'org.seleniumhq.selenium', module = 'selenium-api', version = '4.33.0')
@Grab(group = 'org.seleniumhq.selenium', module = 'selenium-http', version = '4.33.0')
@Grab(group = 'org.seleniumhq.selenium', module = 'selenium-support', version = '4.33.0')
@Grab(group = 'org.seleniumhq.selenium', module = 'selenium-firefox-driver', version = '4.33.0')
@Grab(group = 'org.yaml', module = 'snakeyaml', version = '2.4')
@Grab(group = 'com.google.errorprone', module = 'error_prone_annotations', version = '2.38.0')
@Grab(group = 'info.picocli', module = 'picocli', version = '4.7.7')

// TODO: h2 scraping may need review.

//@Grab(group='org.xerial', module='sqlite-jdbc', version='3.49.1.0')
//@Grab(group = 'org.seleniumhq.selenium', module = 'selenium-java', version = '4.33.0')
/*
https://search.maven.org/solrsearch/select?q=g:org.apache.maven+AND+a:maven&core=gav&rows=20&wt=json
https://search.maven.org/solrsearch/select?q=g:org.apache.maven+AND+a:maven&core=gav&rows=1&wt=json&sort=version+desc
LAst added artifacts: https://search.maven.org/solrsearch/select?q=*:*&rows=10&wt=json&sort=timestamp+desc
curl -s 'https://search.maven.org/solrsearch/select?q=g:org.apache.maven+AND+a:maven&rows=20&wt=json' | jq '.response.docs[].v'
https://search.maven.org/solrsearch/select
curl 'https://search.maven.org/solrsearch/select?q=g:org.apache.maven&a:maven&rows=100&wt=json'
curl 'https://search.maven.org/solrsearch/select?q=g:org.apache.maven+AND+a:maven&rows=1&wt=json&sort=timestamp+desc'

*/

// smi-versions-spider -n=mvn
// smi-versions-spider -a

interface Name {
    String getName()
}

interface Init {
    void init()
}

interface Close {
    void close()
}

interface FilePath {
    String getPath()
}

interface Browser extends FilePath, Init, Close {
    WebDriver getDriver()
}

interface DriverExecute {
    void execute(WebDriver driver)
}

interface Url {
    String getUrl()
}

interface Search {
    Closure<Boolean> getSearcher()
}

class CliArgs {

    @Option(names = ["--name", "-n"], description = "Package name", required = false)
    List<String> packageNames

    @Option(names = ["--all", "-a"], description = "All packages")
    boolean all

    CommandLine commandLine

    CliArgs parseArgs(String[] args) {
        commandLine = new CommandLine(this)
        commandLine.parseArgs(args)
        this
    }
}

class OperatingSystem implements Name {
    String name = System.getProperty("os.name").toLowerCase()
}

class GeckoDriver implements FilePath, Init {
    OperatingSystem operatingSystem

    @Override
    String getPath() {
        def osName = operatingSystem.getName()
        if (osName.contains("win")) {
            "C:\\pub\\setmy.info\\bin\\geckodriver.exe"
        } else if (osName.contains("mac")) {
            "/usr/local/bin/geckodriver"
        } else if (osName.contains("nix") || osName.contains("nux") || osName.contains("aix")) {
            "/opt/setmy.info/bin/geckodriver"
        } else {
            throw new RuntimeException("Unsupported OS: $osName")
        }
    }

    @Override
    void init() {
        System.setProperty("webdriver.gecko.driver", getPath())
    }
}

class Firefox implements Browser {
    OperatingSystem operatingSystem
    FirefoxOptions options
    WebDriver driver

    @Override
    String getPath() {
        def osName = operatingSystem.getName()
        if (osName.contains("win")) {
            "C:\\Program Files\\Mozilla Firefox\\firefox.exe"
        } else if (osName.contains("mac")) {
            "/Applications/Firefox.app/Contents/MacOS/firefox"
        } else if (osName.contains("nix") || osName.contains("nux") || osName.contains("aix")) {
            "/opt/firefox/firefox"
        } else {
            throw new RuntimeException("Unsupported OS: $osName")
        }
    }

    @Override
    void init() {
        options = BrowserOptions.of(getPath())
        driver = new FirefoxDriver(options)
    }

    @Override
    void close() {
        driver.close()
    }
}

// LibreWolf is a Firefox fork: it runs with the same geckodriver and FirefoxDriver,
// only the binary path differs. It is installed the same way as Firefox (see
// src/main/sh/packages/lib/packages/librewolf.package -> extracts to /opt/librewolf).
class Librewolf implements Browser {
    OperatingSystem operatingSystem
    FirefoxOptions options
    WebDriver driver

    @Override
    String getPath() {
        def osName = operatingSystem.getName()
        if (osName.contains("win")) {
            "C:\\Program Files\\LibreWolf\\librewolf.exe"
        } else if (osName.contains("mac")) {
            "/Applications/LibreWolf.app/Contents/MacOS/librewolf"
        } else if (osName.contains("nix") || osName.contains("nux") || osName.contains("aix")) {
            "/opt/librewolf/librewolf"
        } else {
            throw new RuntimeException("Unsupported OS: $osName")
        }
    }

    @Override
    void init() {
        options = BrowserOptions.of(getPath())
        driver = new FirefoxDriver(options)
    }

    @Override
    void close() {
        driver.close()
    }
}

/**
 * Options shared by Firefox and LibreWolf.
 *
 * LibreWolf enables privacy.resistFingerprinting, which makes the browser ask on the first page
 * whether English versions of web pages should be requested. That dialog is a confirmEx, and
 * geckodriver reports an unexpected dialog for it, which ended the crawl of whatever package was
 * being read at the time. privacy.spoof_english = 1 answers it once and for all: do not ask and
 * do not spoof. The prompt behaviour is DISMISS rather than the default "dismiss and notify", so
 * any other dialog a release page opens is closed without failing the command as well.
 */
class BrowserOptions {

    static FirefoxOptions of(String binary) {
        final FirefoxProfile profile = new FirefoxProfile()
        profile.setPreference("privacy.spoof_english", 1)
        profile.setPreference("intl.accept_languages", "en-US, en")
        final FirefoxOptions options = new FirefoxOptions(binary: binary)
        options.setProfile(profile)
        options.setUnhandledPromptBehaviour(UnexpectedAlertBehaviour.DISMISS)
        return options
    }
}

class RulesRegister {
    Map<String, DriverExecute> rulesMap = new HashMap()

    void putAt(String name, DriverExecute rule) {
        rulesMap[name] = rule
    }

    DriverExecute getAt(String name) {
        return rulesMap[name]
    }
}

abstract class DriverExecuteBase {
    static final List<String> packageExtensions = [
        ".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz2", ".tar.xz", ".txz", ".tar.Z",
        ".zip", ".gz", ".bz2", ".xz", ".7z",
        ".deb", ".rpm",
        ".run", ".sh", ".bin",
        ".appimage",
        ".jar",
        ".dmg",
        ".exe"
    ]

    By tag(String name) {
        By.tagName(name)
    }

    By id(String id) {
        By.id(id)
    }

    By className(String id) {
        By.className(id)
    }

    By cssSelector(String selector) {
        By.cssSelector(selector)
    }

    By xpath(String id) {
        By.xpath(id)
    }

    List<String> packageHrefs(List<String> links) {
        def hrefs = links.collect { it.getAttribute("href") }.findAll { it != null }
        def filteredHrefs = hrefs.findAll { href ->
            def hrefLowerCase = href.toLowerCase()
            packageExtensions.any { ext ->
                hrefLowerCase.endsWith(ext)
            }
        }
        return filteredHrefs
    }

    String getVersion(String url) {
        def versionPattern = ~/(?<![a-zA-Z0-9])(\d+\.\d+(\.\d+)?)(?![a-zA-Z0-9])/
        def matcher = (url =~ versionPattern)
        if (matcher.find()) {
            return matcher.group(1)
        }
        ""
    }

    List<String> getHrefs(WebDriver driver) {
        sleep(5000)
        def elements = driver.findElements(tag("a"))
        //println " DEBUG:Elements found: ${elements.size()}"
        def hrefs = elements
            .collect { 
                try {
                    return it.getAttribute("href")
                } catch (Exception e) {
                    return null
                }
            }
            .findAll { it != null }
        //println "DEBUG: Hrefs found: ${hrefs.size()}"
        if (hrefs.size() > 0) {
            //println "DEBUG: Sample hrefs:"
            hrefs.findAll { it.contains("releases/tag") }.take(5).each { /*println "  $it"*/ }
        }
        hrefs
    }

    String sortAndLast(List<String> hrefs) {
        if (!hrefs) {
            throw new RuntimeException("Empty hrefs list for sortAndLast")
        }
        sort(hrefs).last()
    }

    String sortAndFirst(List<String> hrefs) {
        if (!hrefs) {
            throw new RuntimeException("Empty hrefs list for sortAndFirst")
        }
        sort(hrefs).first()
    }

    List<String> sort(List<String> hrefs) {
        hrefs.sort { a, b -> a <=> b }
    }

    /**
     * Alphabetical sort puts selenium-4.9 after selenium-4.40, so version segments are compared
     * as numbers: every run of digits in the href, left to right, missing segments count as 0.
     */
    String sortByVersionAndLast(List<String> hrefs) {
        if (!hrefs) {
            throw new RuntimeException("Empty hrefs list for sortByVersionAndLast")
        }
        hrefs.sort { a, b -> compareNumbers(numbers(a), numbers(b)) }.last()
    }

    private static List<Integer> numbers(String href) {
        (href =~ /\d+/).collect { it.toInteger() }
    }

    private static int compareNumbers(List<Integer> a, List<Integer> b) {
        for (int i = 0; i < Math.max(a.size(), b.size()); i++) {
            int x = i < a.size() ? a[i] : 0
            int y = i < b.size() ? b[i] : 0
            if (x != y) {
                return x <=> y
            }
        }
        return 0
    }
}

class MavenDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {

    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def links = driver.findElements(tag("a"))
        def filteredHrefs = packageHrefs(links)
        // The binary archive of the maven 3 line, which is what the mvn package installs: the page
        // carries the maven 4 line as well, and maven 4 is the mvn4 package. -bin.tar.gz keeps the
        // source archive out, whose name ends in -src.tar.gz.
        def finalFiltered = filteredHrefs.findAll { href ->
            href = href.toLowerCase()
            if (!href.endsWith("-bin.tar.gz")) return false
            if (!href.contains("apache-maven-3.")) return false
            if (href.contains("rc") || href.contains("alpha") || href.contains("beta")) return false

            return true
        }
        if (!finalFiltered) {
            throw new RuntimeException("No maven packages found at ${getUrl()}")
        }
        // By version segments and not alphabetically: a string sort puts 3.9.16 after 3.10.0 and
        // reports the older one as the newest.
        println "${sortByVersionAndLast(finalFiltered)}"
    }

    @Override
    String getUrl() {
        return "https://maven.apache.org/download.cgi"
    }

    @Override
    String getName() {
        return "mvn"
    }
}

class JdkDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {

    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        String firstHref = "https://jdk.java.net/"
        def links = driver.findElements(tag("a"))
        def hrefs = links
            .collect { it.getAttribute("href") }
            .findAll { it != null }
            .findAll { it.toLowerCase().startsWith(firstHref) && it.length() > firstHref.length() }
        //https://jdk.java.net/24
        //Begins with: https://jdk.java.net/ and is longer than that
        if (!hrefs) {
            throw new RuntimeException("No JDK versions found at ${getUrl()}")
        }
        def jdkDownloadPageUrl = hrefs.first()
        //println "jdkDownloadPageUrl ${jdkDownloadPageUrl}"
        driver.get(jdkDownloadPageUrl)
        links = driver.findElements(tag("a"))
        //https://download.java.net/java/GA/jdk24.0.1/24a58e0e276943138bf3e963e6291ac2/9/GPL/openjdk-24.0.1_linux-x64_bin.tar.gz
        def filteredHrefs = packageHrefs(links)
        //filteredHrefs.each { println it }

        def finalFiltered = filteredHrefs.findAll { href ->
            href = href.toLowerCase()
            if (!href.endsWith(".tar.gz")) return false
            if (!href.contains("linux")) return false
            if (!href.contains("x64")) return false
            return true
        }
        finalFiltered.each { println it }
    }

    @Override
    String getUrl() {
        return "https://openjdk.org/"
    }

    @Override
    String getName() {
        return "jdk"
    }
}

class GradleDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://services.gradle.org/distributions/gradle-9.3.1-bin.zip
            if (!href.contains("services.gradle.org/distributions/gradle-")) return false
            if (!href.endsWith("-bin.zip")) return false
            return true
        }
    }

    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        println last
    }

    @Override
    String getUrl() {
        return "https://gradle.org/releases/"
    }

    @Override
    String getName() {
        return "gradle"
    }
}

class CmakeDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {

    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def links = driver.findElements(tag("a"))
        def filteredHrefs = packageHrefs(links)
        def finalFiltered = filteredHrefs.findAll { href ->
            href = href.toLowerCase()
            //linux-x86_64.tar.gz
            if (!href.endsWith(".tar.gz")) return false
            if (!href.contains("linux")) return false
            if (!href.contains("x86_64")) return false
            if (href.contains("-rc")) return false
            return true
        }
        finalFiltered = finalFiltered.sort { a, b -> a <=> b }
        //finalFiltered.each { println it }
        if (!finalFiltered) {
            throw new RuntimeException("No cmake packages found at ${getUrl()}")
        }
        def lastItem = finalFiltered.last()
        println lastItem
    }

    @Override
    String getUrl() {
        return "https://cmake.org/download/"
    }

    @Override
    String getName() {
        return "cmake"
    }
}

class NodeDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {

    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        sleep(1000)
        def links = driver.findElements(tag("a"))
        def filteredHrefs = packageHrefs(links)
        //filteredHrefs.each { println it }
        def finalFiltered = filteredHrefs.findAll { href ->
            href = href.toLowerCase()
            //println "🔗: ${href}"
            //https://nodejs.org/dist/v22.16.0/node-v22.16.0-linux-x64.tar.xz
            //https://nodejs.org/dist/v22.19.0/node-v22.19.0-linux-x64.tar.xz
            //https://nodejs.org/dist/v22.19.0/node-v22.19.0-win-x64.zip
            //https://nodejs.org/dist/v22.19.0/node-v22.19.0.tar.gz
            //https://nodejs.org/dist/v24.13.1/node-v24.13.1-linux-x64.tar.xz
            //Works on Linux correctly.
            if (href.endsWith(".tar.xz") && href.contains("-linux") && href.contains("-x64"))
                return true
            /*if (href.endsWith(".zip") && href.contains("-win") && href.contains("-x64"))
                return true*/
            return false
        }
        finalFiltered = finalFiltered.sort { a, b -> a <=> b }
        finalFiltered.each { println it }
    }

    @Override
    String getUrl() {
        return "https://nodejs.org/en/download"
    }

    @Override
    String getName() {
        return "node"
    }
}

class GroovyDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {

    @Override
    void execute(WebDriver driver) {
        //https://groovy.jfrog.io/ui/native/dist-release-local/groovy-zips/apache-groovy-sdk-4.0.27.zip
        driver.get(getUrl())
        def button = driver.findElements(id("big-download-button"))
        if (!button) {
            throw new RuntimeException("Download button not found at ${getUrl()}")
        }
        button = button.first()
        def version = button.getText()
            .replace("Download ", "")
        //println version
        def downloadUrl = "https://groovy.jfrog.io/ui/native/dist-release-local/groovy-zips/apache-groovy-sdk-${version}.zip"
        println downloadUrl
    }

    @Override
    String getUrl() {
        return "https://groovy.apache.org/download.html"
    }

    @Override
    String getName() {
        return "groovy"
    }
}

class FirefoxDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {

    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def spanElement = driver.findElements(cssSelector(".c-release-version"))
        if (!spanElement) {
            throw new RuntimeException("Release version span not found at ${getUrl()}")
        }
        spanElement = spanElement.first()
        def version = spanElement.getText()
        def downloadUrl = "https://download-installer.cdn.mozilla.net/pub/firefox/releases/${version}/linux-x86_64/en-US/firefox-${version}.tar.xz"
        println downloadUrl
    }

    @Override
    String getUrl() {
        return "https://www.mozilla.org/en-US/firefox/notes/"
    }

    @Override
    String getName() {
        return "firefox"
    }
}

class ThunderbirdDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {

    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def hrefs = getHrefs(driver).findAll(getSearcher()).unique()
        if (!hrefs) {
            throw new RuntimeException("No thunderbird download links found at ${getUrl()}")
        }
        def version = hrefs.first()
            .replaceAll("https://download.mozilla.org/?", "")
            .replaceAll("lang=en-US", "")
            .replaceAll("os=linux64", "")
            .replaceAll("os=win64", "")
            .replaceAll("-SSL", "")
            .replaceAll("product=thunderbird-", "")
            .replaceAll("&", "")
            .replaceAll("\\?", "")
        println "https://download-installer.cdn.mozilla.net/pub/thunderbird/releases/${version}/linux-x86_64/en-US/thunderbird-${version}.tar.xz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://download.mozilla.org/?product=thunderbird-139.0.1-SSL&os=linux64&lang=en-US
            if (!href.contains("product=thunderbird-")) return false
            if (!href.contains("download")) return false
            if (!href.contains("os=linux64")) return false
            if (!href.contains("lang=en-US")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://www.thunderbird.net/en-US/thunderbird/all/"
    }

    @Override
    String getName() {
        return "thunderbird"
    }
}

class SbclDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def first = sortAndFirst(getHrefs(driver).findAll(getSearcher()))
        println first
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // http://prdownloads.sourceforge.net/sbcl/sbcl-2.5.5-x86-64-linux-binary.tar.bz2
            if (!href.contains("/sbcl/sbcl-")) return false
            if (!href.endsWith("-x86-64-linux-binary.tar.bz2")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://www.sbcl.org/platform-table.html"
    }

    @Override
    String getName() {
        return "sbcl"
    }
}

class InfinispanDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // GitHub release assets are loaded via JS — use the REST API instead.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name.startsWith("infinispan-server-") && it.name.endsWith(".zip") }
        if (!asset) throw new RuntimeException("No infinispan-server zip found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/infinispan/infinispan/releases/latest"
    }

    @Override
    String getName() {
        return "infinispan"
    }
}

class GoDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def filtered = getHrefs(driver).findAll(getSearcher())
        def sorted = filtered.sort { a, b ->
            def vA = a.replaceAll(".*/go", "").replaceAll("\\.linux.*", "").split("\\.").collect { it.toInteger() }
            def vB = b.replaceAll(".*/go", "").replaceAll("\\.linux.*", "").split("\\.").collect { it.toInteger() }
            for (int i = 0; i < Math.max(vA.size(), vB.size()); i++) {
                def ai = i < vA.size() ? vA[i] : 0
                def bi = i < vB.size() ? vB[i] : 0
                if (ai != bi) return ai <=> bi
            }
            return 0
        }
        println sorted.last()
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://go.dev/dl/go1.26.0.linux-amd64.tar.gz
            if (!href.contains(".dev/dl/go")) return false
            if (!href.endsWith(".linux-amd64.tar.gz")) return false
            def version = href.replaceAll(".*/go", "").replaceAll("\\.linux.*", "")
            if (version.contains("rc") || version.contains("beta")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://go.dev/dl/"
    }

    @Override
    String getName() {
        return "go"
    }
}

class JuliaDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        println last
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://julialang-s3.julialang.org/bin/linux/x64/1.11/julia-1.11.5-linux-x86_64.tar.gz
            if (!href.contains("/bin/linux/x64/")) return false
            if (!href.endsWith("-linux-x86_64.tar.gz")) return false
            if (href.contains("-alpha")) return false
            if (href.contains("-beta")) return false
            if (href.contains("-rc")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://julialang.org/downloads/manual-downloads/"
    }

    @Override
    String getName() {
        return "julia"
    }
}

class HsqldbDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        //html body div#mid_cont div#sb_left.sidebar_home p font a
        driver.get(getUrl())
        def versions = driver
            .findElements(cssSelector("div#sb_left.sidebar_home p font a"))
            .collect { it.getText() }
            .findAll { it != null && it.contains("latest version ") && it.contains("Download") }
        versions.each {
            def cleaned = it.replace("Download latest version ", "").trim()
            println "https://altushost-swe.dl.sourceforge.net/project/hsqldb/hsqldb/hsqldb_2_7/hsqldb-${cleaned}.zip"
        }
    }

    @Override
    String getUrl() {
        return "https://hsqldb.org/"
    }

    @Override
    String getName() {
        return "hsqldb"
    }
}

class GrailsDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def first = sortAndFirst(getHrefs(driver).findAll(getSearcher()))
        println first
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // println "🔗: ${href}"
            // https://github.com/grails/grails-forge/releases/download/v6.2.3/grails-cli-6.2.3.zip
            // https://github.com/apache/grails-forge/releases/download/v6.2.3/grails-cli-6.2.3.zip
            // https://www.apache.org/dyn/closer.lua/grails/core/7.0.4/distribution/apache-grails-7.0.4-bin.zip?action=download
            // https://www.apache.org/dyn/closer.lua/grails/core/7.0.7/distribution/apache-grails-7.0.7-bin.zip?action=download
            // https://dlcdn.apache.org/grails/core/7.0.7/distribution/apache-grails-7.0.7-bin.zip
            if (!(href.contains("/apache/grails-forge/releases/download/v") || href.contains("/dyn/closer.lua/grails/core"))) return false
            if (!href.contains("-bin.zip")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://grails.apache.org/"
    }

    @Override
    String getName() {
        return "grails"
    }
}

class JenkinsDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def first = sortAndFirst(getHrefs(driver).findAll(getSearcher()))
        println first
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://get.jenkins.io/war-stable/2.504.2/jenkins.war
            if (!href.contains("/war-stable/")) return false
            if (!href.endsWith("/jenkins.war")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://www.jenkins.io/download/"
    }

    @Override
    String getName() {
        return "jenkins"
    }
}

class SeleniumDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortByVersionAndLast(getHrefs(driver).findAll(getSearcher()))
        println last
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/SeleniumHQ/selenium/releases/download/selenium-4.33.0/selenium-server-4.33.0.jar
            if (!href.contains("/SeleniumHQ/selenium/releases/download/selenium-")) return false
            if (!href.endsWith(".jar")) return false
            if (!href.contains("selenium-server-")) return false
            if (href.contains("-alpha")) return false
            if (href.contains("-beta")) return false
            if (href.contains("-rc")) return false
            if (href.contains("selenium-server-standalone-")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://www.selenium.dev/downloads/"
    }

    @Override
    String getName() {
        return "selenium"
    }
}

class GeckodriverDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("mozilla/geckodriver/releases/tag/v")[1]
        println "https://github.com/mozilla/geckodriver/releases/download/v${version}/geckodriver-v${version}-linux64.tar.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/mozilla/geckodriver/releases/tag/v0.36.0
            href = href.toLowerCase()
            if (!href.contains("/mozilla/geckodriver/releases/tag/v")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/mozilla/geckodriver/releases"
    }

    @Override
    String getName() {
        return "geckodriver"
    }
}

class BazelDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("bazelbuild/bazel/releases/tag/")[1]
        println "https://github.com/bazelbuild/bazel/releases/download/${version}/bazel-${version}-linux-x86_64"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/bazelbuild/bazel/releases/tag/8.2.1
            href = href.toLowerCase()
            if (!href.contains("/bazelbuild/bazel/releases/tag/")) return false
            if (href.contains("rc")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/bazelbuild/bazel/releases"
    }

    @Override
    String getName() {
        return "bazel"
    }
}

class JanetDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("janet-lang/janet/releases/tag/v")[1]
        println "https://github.com/janet-lang/janet/releases/download/v${version}/janet-v${version}-linux-x64.tar.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/janet-lang/janet/releases/tag/v1.38.0
            href = href.toLowerCase()
            if (!href.contains("/janet-lang/janet/releases/tag/v")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/janet-lang/janet/releases"
    }

    @Override
    String getName() {
        return "janet"
    }
}

class ChromedriverDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def elements = driver.findElements(cssSelector("html body section#stable.status-ok p code"))
        if (!elements) {
            throw new RuntimeException("Stable version code element not found at ${getUrl()}")
        }
        def version = elements.first().getText()
        println "https://storage.googleapis.com/chrome-for-testing-public/${version}/linux64/chromedriver-linux64.zip"
    }

    @Override
    String getUrl() {
        return "https://googlechromelabs.github.io/chrome-for-testing/"
    }

    @Override
    String getName() {
        return "chromedriver"
    }
}

class TomcatDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // The rule was a TODO that only opened the project page and printed nothing, so tomcat was
        // crawled and reported nothing, and the version of the package file was left behind until
        // its download was a 404: the mirror carries only the current releases of a branch. The
        // branch is the one the package installs, TOMCAT_MAJOR_VERSION=11, and the newest version
        // of the listing is the one that can be downloaded at all.
        // https://dlcdn.apache.org/tomcat/tomcat-11/v11.0.27/bin/apache-tomcat-11.0.27.tar.gz
        def pageText = new URL(getUrl()).text
        def urls = (pageText =~ /href="v(\d+\.\d+\.\d+)\//).collect { match ->
            "${getUrl()}v${match[1]}/bin/apache-tomcat-${match[1]}.tar.gz".toString()
        }
        if (urls.isEmpty()) throw new RuntimeException("No tomcat versions found at ${getUrl()}")
        println sortByVersionAndLast(urls)
    }

    @Override
    String getUrl() {
        return "https://dlcdn.apache.org/tomcat/tomcat-11/"
    }

    @Override
    String getName() {
        return "tomcat"
    }
}

class NetbeansDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        // https://dlcdn.apache.org/netbeans/netbeans/29/netbeans-29-bin.zip
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("/apache/netbeans/releases/tag/")[1]
        println "https://dlcdn.apache.org/netbeans/netbeans/${version}/netbeans-${version}-bin.zip"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/apache/netbeans/releases/tag/29
            href = href.toLowerCase()
            if (!href.contains("/apache/netbeans/releases/tag/")) return false
            if (href.contains("-rc")) return false
            def tag = href.split("/tag/").last()
            if (!tag.isInteger()) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/apache/netbeans/releases"
    }

    @Override
    String getName() {
        return "netbeans"
    }
}

class PythonDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        // One line per series, the newest release of each, as there is a package per series from
        // python311 to python315. The page lists every release of every series, newest first, so
        // the first match of a prefix is the newest release of that series. 3.9 and 3.10 are end
        // of life and are not packaged any more, so they are not reported either, and a series
        // that is not packaged yet is not listed here: a prefix is added when a package for that
        // series is added, so a new series is adopted deliberately and not the day it appears.
        //
        // The list is not cut to the first ten entries any more. The ten newest releases of the
        // page are the ten newest of all series together, which in practice is the current series
        // and the one before it, so the older series were reported as nothing at all and their
        // packages were never seen to be behind. The page holds no pre-release in this list, so
        // the newest match is a real one.
        def allowedPrefixes = ['3.11.', '3.12.', '3.13.', '3.14.', '3.15.']
        def versions = driver
            .findElements(cssSelector("li span.release-number a"))
            .collect { it.getText() }
            .findAll { it != null }
            .collect { it.replace('Python ', '') }

        def filteredVersions = allowedPrefixes.collect { prefix ->
            versions.find { v -> v.startsWith(prefix) }
        }.findAll { it != null }
        filteredVersions.each {
            println "https://www.python.org/ftp/python/${it}/Python-${it}.tgz"
        }
    }

    @Override
    String getUrl() {
        return "https://www.python.org/downloads/"
    }

    @Override
    String getName() {
        return "python"
    }
}

class H2DriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def first = sortAndFirst(getHrefs(driver).findAll(getSearcher()))
        def version = first.split("/h2-")[1].replace(".jar", "")
        println "https://search.maven.org/remotecontent?filepath=com/h2database/h2/${version}/h2-${version}.jar"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://search.maven.org/remotecontent?filepath=com/h2database/h2/2.4.240/h2-2.4.240.jar
            href = href.toLowerCase()
            if (!href.contains("com/h2database/h2/")) return false
            if (!href.endsWith(".jar")) return false
            if (!href.startsWith("https://search.maven.org/remotecontent")) return false
            if (href.contains("-javadoc")) return false
            if (href.contains("-sources")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://h2database.com/html/download.html"
    }

    @Override
    String getName() {
        return "h2"
    }
}

class ArgoDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("argoproj/argo-workflows/releases/tag/v")[1]
        println "https://github.com/argoproj/argo-workflows/releases/download/v${version}/argo-linux-amd64.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/argoproj/argo-workflows/releases/tag/v3.6.10
            href = href.toLowerCase()
            if (!href.contains("/argoproj/argo-workflows/releases/tag/v")) return false
            if (href.contains("-rc")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/argoproj/argo-workflows/releases/"
    }

    @Override
    String getName() {
        return "argo"
    }
}

class MITMProxyDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        // https://downloads.mitmproxy.org/12.2.1/mitmproxy-12.2.1-linux-x86_64.tar.gz
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("/mitmproxy/mitmproxy/releases/tag/v")[1]
        println "https://downloads.mitmproxy.org/${version}/mitmproxy-${version}-linux-x86_64.tar.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/mitmproxy/mitmproxy/releases/tag/v12.2.1
            href = href.toLowerCase()
            if (!href.contains("/mitmproxy/mitmproxy/releases/tag/v")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/mitmproxy/mitmproxy/releases"
    }

    @Override
    String getName() {
        return "mitmproxy"
    }
}

class SolrDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        //https://dlcdn.apache.org/solr/solr/9.8.1/solr-9.8.1.tgz
        //https://dlcdn.apache.org/solr/solr/9.9.0/solr-9.9.0.tgz
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        //println "🔗: ${last}"
        def version = last.split("/solr/solr/")[1].split("/")[0]//.replace("/", "")
        println "https://dlcdn.apache.org/solr/solr/${version}/solr-${version}.tgz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // println "🔗: ${href}"
            // https://www.apache.org/dyn/closer.lua/solr/solr/9.9.0/solr-9.9.0.tgz?action=download
            href = href.toLowerCase()
            if (!href.contains("/solr/solr")) return false
            if (!href.contains("solr-")) return false
            if (!href.contains(".tgz")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://solr.apache.org/downloads.html"
    }

    @Override
    String getName() {
        return "solr"
    }
}

class LibreOfficeDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {

    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        println last
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://download.documentfoundation.org/libreoffice/stable/26.2.5/rpm/x86_64/LibreOffice_26.2.5_Linux_x86-64_rpm.tar.gz
            if (!href.contains("download.documentfoundation.org/libreoffice/stable/")) return false
            if (!href.contains("/rpm/x86_64/LibreOffice_")) return false
            if (!href.endsWith("_Linux_x86-64_rpm.tar.gz")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://www.libreoffice.org/download/download-libreoffice/"
    }

    @Override
    String getName() {
        return "libreoffice"
    }
}

class MvndDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("/apache/maven-mvnd/releases/tag/")[1]
        // https://dlcdn.apache.org/maven/mvnd/1.0.3/maven-mvnd-1.0.3-linux-amd64.tar.gz
        println "https://dlcdn.apache.org/maven/mvnd/${version}/maven-mvnd-${version}-linux-amd64.tar.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/apache/maven-mvnd/releases/tag/1.0.3
            if (!href.contains("/apache/maven-mvnd/releases/tag/")) return false
            def lower = href.toLowerCase()
            if (lower =~ /-m\d/ || lower.contains("-alpha") || lower.contains("-beta") || lower.contains("-rc")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/apache/maven-mvnd/releases"
    }

    @Override
    String getName() {
        return "mvnd"
    }
}

class CmDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("camunda-modeler/releases/tag/v")[1]
        println "https://github.com/camunda/camunda-modeler/releases/download/v${version}/camunda-modeler-${version}-linux-x64.tar.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/camunda/camunda-modeler/releases/tag/v5.32.0
            href = href.toLowerCase()
            if (!href.contains("/camunda/camunda-modeler/releases/tag/v")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/camunda/camunda-modeler/releases"
    }

    @Override
    String getName() {
        return "cm"
    }
}

class ZeebeDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        // The release assets of the page are loaded by JS, so the tag href is read and the
        // download URL is built from it, the way the cm rule does it for the modeler.
        def last = sortByVersionAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("/camunda/camunda/releases/tag/")[1]
        println "https://github.com/camunda/camunda/releases/download/${version}/camunda-zeebe-${version}.tar.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/camunda/camunda/releases/tag/8.10.9
            if (!href.contains("/camunda/camunda/releases/tag/")) return false
            def parts = href.split("/camunda/camunda/releases/tag/")
            if (parts.size() < 2) return false
            // The page carries the maintained 8.8, 8.9 and 8.10 lines beside the alpha and rc
            // tags of the next one, so only a plain three part version is taken.
            return parts[1] ==~ /\d+\.\d+\.\d+/
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/camunda/camunda/releases"
    }

    @Override
    String getName() {
        return "zeebe"
    }
}

class FlowableDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // GitHub release assets are loaded via JS — use the REST API instead.
        // https://github.com/flowable/flowable-engine/releases/download/flowable-8.0.0/flowable-8.0.0.zip
        // releases/latest is the newest release that is not a pre-release.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name ==~ /flowable-\d+\.\d+\.\d+\.zip/ }
        if (!asset) throw new RuntimeException("No flowable zip found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/flowable/flowable-engine/releases/latest"
    }

    @Override
    String getName() {
        return "flowable"
    }
}

/**
 * Newest version of a package in the metadata of a yum repository: repomd.xml names primary.xml.gz, which lists
 * every package with its version and release. For download pages that are built by JS.
 */
class YumMetadata {
    static Map newest(String baseUrl, String packageName, String arch) {
        def repomd = new URL(baseUrl + "repodata/repomd.xml").text
        def primary = (repomd =~ /href="(repodata\/[^"]*primary\.xml\.gz)"/)[0][1]
        def xml = new java.util.zip.GZIPInputStream(new URL(baseUrl + primary).openStream()).getText("UTF-8")
        def pattern = ~("<name>" + java.util.regex.Pattern.quote(packageName) + "</name>\\s*<arch>"
            + java.util.regex.Pattern.quote(arch) + "</arch>\\s*<version epoch=\"\\d+\" ver=\"([^\"]+)\" rel=\"([^\"]+)\"")
        def releases = (xml =~ pattern).collect { [version: it[1], release: it[2]] }
        if (!releases) throw new RuntimeException("No ${packageName} ${arch} package found in ${baseUrl}")
        return releases.max { a, b ->
            def vA = a.version.split("\\.").collect { it.toInteger() }
            def vB = b.version.split("\\.").collect { it.toInteger() }
            for (int i = 0; i < Math.max(vA.size(), vB.size()); i++) {
                def diff = (i < vA.size() ? vA[i] : 0) <=> (i < vB.size() ? vB[i] : 0)
                if (diff != 0) return diff
            }
            return a.release.toInteger() <=> b.release.toInteger()
        }
    }
}

class Neo4jDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // The deployment center page is built by JS, the yum repository lists every release of the stable/latest
        // line instead. neo4j is the community package, neo4j-enterprise the enterprise one.
        // https://dist.neo4j.org/rpm/neo4j-2026.10.2-1.noarch.rpm
        def last = YumMetadata.newest(getUrl(), "neo4j", "noarch")
        println "https://dist.neo4j.org/rpm/neo4j-${last.version}-${last.release}.noarch.rpm"
    }

    @Override
    String getUrl() {
        return "https://yum.neo4j.com/stable/latest/"
    }

    @Override
    String getName() {
        return "neo4j"
    }
}

class OpensearchDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // The downloads page is built by JS, the yum repository of the 3.x line lists every release instead.
        // https://artifacts.opensearch.org/releases/bundle/opensearch/3.10.0/opensearch-3.10.0-linux-x64.rpm
        def last = YumMetadata.newest(getUrl(), "opensearch", "x86_64")
        println "https://artifacts.opensearch.org/releases/bundle/opensearch/${last.version}/opensearch-${last.version}-linux-x64.rpm"
    }

    @Override
    String getUrl() {
        return "https://artifacts.opensearch.org/releases/bundle/opensearch/3.x/yum/"
    }

    @Override
    String getName() {
        return "opensearch"
    }
}

class OpensearchDashboardDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://artifacts.opensearch.org/releases/bundle/opensearch-dashboards/3.10.0/opensearch-dashboards-3.10.0-linux-x64.rpm
        def last = YumMetadata.newest(getUrl(), "opensearch-dashboards", "x86_64")
        println "https://artifacts.opensearch.org/releases/bundle/opensearch-dashboards/${last.version}/opensearch-dashboards-${last.version}-linux-x64.rpm"
    }

    @Override
    String getUrl() {
        return "https://artifacts.opensearch.org/releases/bundle/opensearch-dashboards/3.x/yum/"
    }

    @Override
    String getName() {
        return "opensearch-dashboard"
    }
}

class GitFlowNextDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def hrefs = getHrefs(driver)
        def filtered = hrefs.findAll(getSearcher())
        if (!filtered) {
             filtered = hrefs.findAll { it.contains("/gittower/git-flow-next/releases/tag/") }.collect { it.startsWith("/") ? "https://github.com" + it : it }.findAll(getSearcher())
        }
        def last = sortAndLast(filtered)
        def version = last.split("git-flow-next/releases/tag/")[1]
        println "https://github.com/gittower/git-flow-next/releases/download/${version}/git-flow-next-${version}-linux-amd64.tar.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/gittower/git-flow-next/releases/download/v1.0.0/git-flow-next-v1.0.0-linux-amd64.tar.gz
            if (!href.contains("/gittower/git-flow-next/releases/tag/")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://github.com/gittower/git-flow-next/releases"
    }

    @Override
    String getName() {
        return "git-flow-next"
    }
}

class GraphvizDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def first = sortAndFirst(getHrefs(driver).findAll(getSearcher()))
        println first
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://gitlab.com/api/v4/projects/4207231/packages/generic/graphviz-releases/12.2.1/windows_10_cmake_Release_graphviz-install-12.2.1-win64.exe
            href = href.toLowerCase()
            if (!href.contains("/packages/generic/graphviz-releases/")) return false
            if (!href.endsWith("-win64.exe")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://graphviz.org/download/"
    }

    @Override
    String getName() {
        return "graphviz"
    }
}

class InnosetupDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        sleep(5000)
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        println last
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/jrsoftware/issrc/releases/download/is-6_7_1/innosetup-6.7.1.exe
            if (!href.toLowerCase().contains("innosetup-")) return false
            if (!href.toLowerCase().endsWith(".exe")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://jrsoftware.org/isdl.php"
    }

    @Override
    String getName() {
        return "innosetup"
    }
}

class ElixirDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/elixir-lang/elixir/releases/download/v1.20.5/elixir-otp-29.zip
        //
        // releases/latest of the API is the release labelled Latest, so neither a pre-release such
        // as v1.21.0-rc.0 nor the moving tag v1.21-latest is reported, which the release page did
        // and which the rule filtered out by the shape of the tag until now. The page is read as
        // JSON and not with the driver, as the gh, glab, lean and elan rules do it, because the
        // assets of a release are loaded by JS and are not in the static DOM.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        // One release carries a zip per Erlang/OTP version it supports, elixir-otp-27.zip,
        // elixir-otp-28.zip and elixir-otp-29.zip for 1.20.5, and the newest OTP is the one to
        // report. The number was written into this rule and named OTP 27 whatever the release
        // held, so it reported the oldest build of the release and would report a file that is
        // gone as soon as a release drops OTP 27.
        def assets = json.assets
            .findAll { it.name ==~ /elixir-otp-[0-9]+\.zip/ }
            .collect { it.browser_download_url }
        if (!assets) {
            throw new RuntimeException("No elixir-otp-NN.zip found in the latest elixir release")
        }
        // Version segments as numbers, so that OTP 29 wins over OTP 9 and 1.20.5 over 1.9.5, which
        // the alphabetical sort of the earlier rule got wrong.
        println sortByVersionAndLast(assets)
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/elixir-lang/elixir/releases/latest"
    }

    @Override
    String getName() {
        return "elixir"
    }
}

class IdeaDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // JetBrains download page is a Next.js SPA — download links are not in static DOM.
        // Use the data API instead.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        println json.IIU[0].downloads.linux.link
    }

    @Override
    String getUrl() {
        return "https://data.services.jetbrains.com/products/releases?code=IIU&latest=true&type=release"
    }

    @Override
    String getName() {
        return "idea"
    }
}

class PycharmDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        println json.PCP[0].downloads.linux.link
    }

    @Override
    String getUrl() {
        return "https://data.services.jetbrains.com/products/releases?code=PCP&latest=true&type=release"
    }

    @Override
    String getName() {
        return "pycharm"
    }
}

class ClionDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        println json.CL[0].downloads.linux.link
    }

    @Override
    String getUrl() {
        return "https://data.services.jetbrains.com/products/releases?code=CL&latest=true&type=release"
    }

    @Override
    String getName() {
        return "clion"
    }
}

class LibrewolfDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        println last
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://dl.librewolf.net/librewolf/153.0-3/librewolf-153.0-3-linux-x86_64-package.tar.xz
            if (!href.contains("librewolf")) return false
            if (!href.contains("linux-x86_64-package.tar.xz")) return false
            if (href.endsWith(".sig")) return false
            if (href.endsWith(".sha256sum")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://codeberg.org/librewolf/bsys6/releases"
    }

    @Override
    String getName() {
        return "librewolf"
    }
}

class NsisDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // SourceForge uses cookie/JS gating in Selenium — fetch page text directly.
        // https://prdownloads.sourceforge.net/nsis/nsis-3.12-setup.exe?download
        def pageText = new URL(getUrl()).text
        def matcher = (pageText =~ /prdownloads\.sourceforge\.net\/nsis\/(nsis-[\d.]+-setup\.exe)\?download/)
        if (!matcher.find()) throw new RuntimeException("No NSIS download link found")
        println "https://prdownloads.sourceforge.net/nsis/${matcher.group(1)}?download"
    }

    @Override
    String getUrl() {
        return "https://nsis.sourceforge.io/Download"
    }

    @Override
    String getName() {
        return "nsis"
    }
}

class GreenMailDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://repo1.maven.org/maven2/com/icegreen/greenmail-standalone/2.1.12/greenmail-standalone-2.1.12.jar
        // GitHub tag format: release-X.Y.Z
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def version = json.tag_name.replaceAll(/^release-/, '')
        println "https://repo1.maven.org/maven2/com/icegreen/greenmail-standalone/${version}/greenmail-standalone-${version}.jar"
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/greenmail-mail-test/greenmail/releases/latest"
    }

    @Override
    String getName() {
        return "greenmail"
    }
}

class NginxDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://nginx.org/packages/centos/10/x86_64/RPMS/nginx-1.30.4-1.el10.ngx.x86_64.rpm
        def pageText = new URL(getUrl()).text
        def versions = (pageText =~ /nginx-(\d+\.\d+\.\d+)-\d+\.el10\.ngx\.x86_64\.rpm/)
            .collect { it[1] }.unique()
        if (versions.isEmpty()) throw new RuntimeException("No nginx RPM versions found")
        def highestVersion = versions.sort { a, b ->
            def av = a.tokenize('.'); def bv = b.tokenize('.')
            for (int i = 0; i < Math.max(av.size(), bv.size()); i++) {
                int ai = i < av.size() ? av[i].toInteger() : 0
                int bi = i < bv.size() ? bv[i].toInteger() : 0
                if (ai != bi) return ai <=> bi
            }
            return 0
        }.last()
        println "https://nginx.org/packages/centos/10/x86_64/RPMS/nginx-${highestVersion}-1.el10.ngx.x86_64.rpm"
    }

    @Override
    String getUrl() {
        return "https://nginx.org/packages/centos/10/x86_64/RPMS/"
    }

    @Override
    String getName() {
        return "nginx"
    }
}

class KeycloakDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        println last
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://github.com/keycloak/keycloak/releases/download/26.7.1/keycloak-26.7.1.tar.gz
            href = href.toLowerCase()
            if (!href.contains("/keycloak/keycloak/releases/download/")) return false
            if (!href.contains("/keycloak-")) return false
            if (!href.endsWith(".tar.gz")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://www.keycloak.org/downloads"
    }

    @Override
    String getName() {
        return "keycloak"
    }
}

class OpenbaoDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // GitHub release assets are loaded via JS — use the REST API instead.
        // https://github.com/openbao/openbao/releases/download/v2.6.1/openbao_2.6.1_linux_amd64.tar.gz
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        // openbao-hsm_*_linux_amd64.tar.gz is the HSM enabled variant, not the plain one.
        def asset = json.assets.find { it.name.startsWith("openbao_") && it.name.endsWith("_linux_amd64.tar.gz") }
        if (!asset) throw new RuntimeException("No openbao linux amd64 tar.gz found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/openbao/openbao/releases/latest"
    }

    @Override
    String getName() {
        return "openbao"
    }
}

class JenkinsPluginManagerDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/jenkinsci/plugin-installation-manager-tool/releases/download/2.15.0/jenkins-plugin-manager-2.15.0.jar
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name.startsWith("jenkins-plugin-manager-") && it.name.endsWith(".jar") }
        if (!asset) throw new RuntimeException("No jenkins-plugin-manager jar found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/jenkinsci/plugin-installation-manager-tool/releases/latest"
    }

    @Override
    String getName() {
        return "jpm"
    }
}

class LiquibaseDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/liquibase/liquibase/releases/download/v5.0.4/liquibase-5.0.4.tar.gz
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name ==~ /liquibase-[0-9.]+\.tar\.gz/ }
        if (!asset) throw new RuntimeException("No liquibase tar.gz found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/liquibase/liquibase/releases/latest"
    }

    @Override
    String getName() {
        return "liquibase"
    }
}

class PgjdbcDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://jdbc.postgresql.org/download/postgresql-42.7.14.jar
        def matcher = new URL(getUrl()).text =~ /https:\/\/jdbc\.postgresql\.org\/download\/postgresql-[0-9.]+\.jar/
        if (!matcher.find()) throw new RuntimeException("No postgresql jar found on the download page")
        println matcher.group()
    }

    @Override
    String getUrl() {
        return "https://jdbc.postgresql.org/download/"
    }

    @Override
    String getName() {
        return "pgjdbc"
    }
}

class DerbyDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://dlcdn.apache.org/db/derby/db-derby-10.17.1.0/db-derby-10.17.1.0-bin.tar.gz
        def versions = (new URL(getUrl()).text =~ /db-derby-([0-9.]+)\//).collect { it[1] }.unique()
        if (!versions) throw new RuntimeException("No derby release found at ${getUrl()}")
        def version = sortByVersionAndLast(versions)
        println "${getUrl()}db-derby-${version}/db-derby-${version}-bin.tar.gz"
    }

    @Override
    String getUrl() {
        return "https://dlcdn.apache.org/db/derby/"
    }

    @Override
    String getName() {
        return "derby"
    }
}

class SqliteJdbcDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/xerial/sqlite-jdbc/releases/download/3.54.1.0/sqlite-jdbc-3.54.1.0.jar
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name ==~ /sqlite-jdbc-[0-9.]+\.jar/ }
        if (!asset) throw new RuntimeException("No sqlite-jdbc jar found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/xerial/sqlite-jdbc/releases/latest"
    }

    @Override
    String getName() {
        return "sqlitejdbc"
    }
}

class TorBrowserDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://dist.torproject.org/torbrowser/16.0.3/tor-browser-linux-x86_64-16.0.3.tar.xz
        def versions = (new URL(getUrl()).text =~ /href="([0-9]+(?:\.[0-9]+)+)\/"/).collect { it[1] }.unique()
        if (!versions) throw new RuntimeException("No Tor Browser release found at ${getUrl()}")
        def version = sortByVersionAndLast(versions)
        println "${getUrl()}${version}/tor-browser-linux-x86_64-${version}.tar.xz"
    }

    @Override
    String getUrl() {
        return "https://dist.torproject.org/torbrowser/"
    }

    @Override
    String getName() {
        return "torbrowser"
    }
}

class NinjaDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/ninja-build/ninja/releases/download/v1.13.1/ninja-linux.zip
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name == "ninja-linux.zip" }
        if (!asset) throw new RuntimeException("No ninja-linux.zip found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/ninja-build/ninja/releases/latest"
    }

    @Override
    String getName() {
        return "ninja"
    }
}

class LeanDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/leanprover/lean4/releases/download/v4.37.1/lean-4.37.1-linux.zip
        // releases/latest is the release labelled Latest, the -rc pre-releases are left out.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name.startsWith("lean-") && it.name.endsWith("-linux.zip") }
        if (!asset) throw new RuntimeException("No lean linux zip found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/leanprover/lean4/releases/latest"
    }

    @Override
    String getName() {
        return "lean"
    }
}

class ElanDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/leanprover/elan/releases/download/v4.5.0/elan-x86_64-unknown-linux-gnu.tar.gz
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name == "elan-x86_64-unknown-linux-gnu.tar.gz" }
        if (!asset) throw new RuntimeException("No elan linux x86_64 tar.gz found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/leanprover/elan/releases/latest"
    }

    @Override
    String getName() {
        return "elan"
    }
}

class GhDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/cli/cli/releases/download/v2.108.0/gh_2.108.0_linux_amd64.tar.gz
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name.startsWith("gh_") && it.name.endsWith("_linux_amd64.tar.gz") }
        if (!asset) throw new RuntimeException("No gh linux amd64 tar.gz found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/cli/cli/releases/latest"
    }

    @Override
    String getName() {
        return "gh"
    }
}

class GlabDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://gitlab.com/gitlab-org/cli/-/releases/v1.140.0/downloads/glab_1.140.0_linux_amd64.tar.gz
        // permalink/latest is the newest release that is not an upcoming one; GitLab answers it with a redirect.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def version = json.tag_name.replaceAll(/^v/, '')
        println "https://gitlab.com/gitlab-org/cli/-/releases/v${version}/downloads/glab_${version}_linux_amd64.tar.gz"
    }

    @Override
    String getUrl() {
        return "https://gitlab.com/api/v4/projects/gitlab-org%2Fcli/releases/permalink/latest"
    }

    @Override
    String getName() {
        return "glab"
    }
}

class HfDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://pypi.org/project/huggingface-hub/2.8.0/
        // releases/latest is the newest release that is not a prerelease; its name is a long title, the tag is the version.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def version = json.tag_name.replaceAll(/^v/, '')
        println "https://pypi.org/project/huggingface-hub/${version}/"
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/huggingface/huggingface_hub/releases/latest"
    }

    @Override
    String getName() {
        return "hf"
    }
}

class K3sDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/k3s-io/k3s/releases/download/v1.37.4%2Bk3s1/k3s
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name == "k3s" }
        if (!asset) throw new RuntimeException("No k3s found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/k3s-io/k3s/releases/latest"
    }

    @Override
    String getName() {
        return "k3s"
    }
}

class KubectlDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://dl.k8s.io/release/v1.38.0/bin/linux/amd64/kubectl
        def version = new URL(getUrl()).text.trim()
        if (!(version ==~ /v[0-9]+\.[0-9]+\.[0-9]+/)) throw new RuntimeException("No kubectl version in ${getUrl()}: ${version}")
        println "https://dl.k8s.io/release/${version}/bin/linux/amd64/kubectl"
    }

    @Override
    String getUrl() {
        return "https://dl.k8s.io/release/stable.txt"
    }

    @Override
    String getName() {
        return "kubectl"
    }
}

class MinikubeDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/kubernetes/minikube/releases/download/v1.39.0/minikube-linux-amd64
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name == "minikube-linux-amd64" }
        if (!asset) throw new RuntimeException("No minikube-linux-amd64 found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/kubernetes/minikube/releases/latest"
    }

    @Override
    String getName() {
        return "minikube"
    }
}

class VscodeDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://vscode.download.prss.microsoft.com/dbazure/download/stable/5333c1dd678257d8b3d71cbd683e0923ad2d3d0d/code-stable-x64-1797643138.tar.gz
        // The update API of VS Code names the tar.gz, its version, commit and SHA-256: all of vscode.package.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        println json.url
        println "version ${json.productVersion} commit ${json.version} sha256 ${json.sha256hash}"
    }

    @Override
    String getUrl() {
        return "https://update.code.visualstudio.com/api/update/linux-x64/stable/latest"
    }

    @Override
    String getName() {
        return "vscode"
    }
}

class OpentofuDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/opentofu/opentofu/releases/tag/v1.13.13
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        println json.html_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/opentofu/opentofu/releases/latest"
    }

    @Override
    String getName() {
        return "opentofu"
    }
}

class AwscliDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://awscli.amazonaws.com/awscli-exe-linux-x86_64-2.44.8.zip
        // AWS CLI v2 has no GitHub releases; the first version heading of its changelog is the latest release.
        def version = new URL(getUrl()).text.readLines().find { it ==~ /[0-9]+\.[0-9]+\.[0-9]+/ }
        if (!version) throw new RuntimeException("No version in ${getUrl()}")
        println "https://awscli.amazonaws.com/awscli-exe-linux-x86_64-${version}.zip"
    }

    @Override
    String getUrl() {
        return "https://raw.githubusercontent.com/aws/aws-cli/v2/CHANGELOG.rst"
    }

    @Override
    String getName() {
        return "awscli"
    }
}

class CodexDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/openai/codex/releases/tag/rust-v0.180.0
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        println json.html_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/openai/codex/releases/latest"
    }

    @Override
    String getName() {
        return "codex"
    }
}

class LlamaDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/ggml-org/llama.cpp/releases/tag/b13719
        // latest of the llama.app installer bucket is the build it installs; the GitHub tag list is too long to search.
        def version = new URL(getUrl()).text.trim()
        if (!(version ==~ /b[0-9]+/)) throw new RuntimeException("No llama build in ${getUrl()}: ${version}")
        println "https://github.com/ggml-org/llama.cpp/releases/tag/${version}"
    }

    @Override
    String getUrl() {
        return "https://huggingface.co/buckets/ggml-org/install.sh/resolve/latest"
    }

    @Override
    String getName() {
        return "llama"
    }
}

class OllamaDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/ollama/ollama/releases/download/v0.40.26/ollama-linux-amd64.tar.zst
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name == "ollama-linux-amd64.tar.zst" }
        if (!asset) throw new RuntimeException("No ollama-linux-amd64.tar.zst found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/ollama/ollama/releases/latest"
    }

    @Override
    String getName() {
        return "ollama"
    }
}

class VllmDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://pypi.org/project/vllm/0.36.0/
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        println "https://pypi.org/project/vllm/${json.info.version}/"
    }

    @Override
    String getUrl() {
        return "https://pypi.org/pypi/vllm/json"
    }

    @Override
    String getName() {
        return "vllm"
    }
}

class BbCliDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/bb-cli/bb-cli/releases/download/1.4.1/bb
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name == "bb" }
        if (!asset) throw new RuntimeException("No bb found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/bb-cli/bb-cli/releases/latest"
    }

    @Override
    String getName() {
        return "bb-cli"
    }
}

class LFEDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def version = json.tag_name.replaceAll(/^v/, '')
        println "https://github.com/lfe/lfe/archive/refs/tags/v${version}.tar.gz"
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/lfe/lfe/releases/latest"
    }

    @Override
    String getName() {
        return "lfe"
    }
}

class ZookeeperDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url, Search {
    @Override
    void execute(WebDriver driver) {
        driver.get(getUrl())
        def last = sortAndLast(getHrefs(driver).findAll(getSearcher()))
        def version = last.split("/zookeeper-")[1].split("/")[0]
        println "https://dlcdn.apache.org/zookeeper/zookeeper-${version}/apache-zookeeper-${version}-bin.tar.gz"
    }

    Closure<Boolean> getSearcher() {
        return { href ->
            // https://www.apache.org/dyn/closer.lua/zookeeper/zookeeper-3.9.5/apache-zookeeper-3.9.5-bin.tar.gz
            href = href.toLowerCase()
            if (!href.contains("/zookeeper/zookeeper-")) return false
            if (!href.contains("apache-zookeeper-")) return false
            if (!href.endsWith("-bin.tar.gz")) return false
            return true
        }
    }

    @Override
    String getUrl() {
        return "https://zookeeper.apache.org/releases.html"
    }

    @Override
    String getName() {
        return "zookeeper"
    }
}

class TelegramDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/telegramdesktop/tdesktop/releases/download/v7.3.1/td-setup-linux-x64-7.3.1.tar.xz
        // The name of the asset is taken from the release and not built out of the version, because
        // the project has renamed it once already, from tsetup.<version>.tar.xz, and a built name
        // that no longer exists is a URL this spider reports as if it were good.
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name.startsWith("td-setup-linux-x64-") && it.name.endsWith(".tar.xz") }
        if (!asset) throw new RuntimeException("No telegram linux x64 tar.xz found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/telegramdesktop/tdesktop/releases/latest"
    }

    @Override
    String getName() {
        return "telegram"
    }
}

class FreenginxDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // The page carries two tables, the mainline one first and the stable one after the
        // "Stable version" heading. Only the stable tarball is wanted, so the text is cut at
        // that heading before the first freenginx-<version>.tar.gz link is read.
        // https://freenginx.org/download/freenginx-1.30.1.tar.gz
        def pageText = new URL(getUrl()).text
        def stableIndex = pageText.indexOf("Stable version")
        if (stableIndex < 0) throw new RuntimeException("No stable version section at ${getUrl()}")
        def stableText = pageText.substring(stableIndex)
        def matcher = (stableText =~ /\/download\/freenginx-(\d+\.\d+\.\d+)\.tar\.gz/)
        if (!matcher.find()) throw new RuntimeException("No stable freenginx tarball found at ${getUrl()}")
        def version = matcher.group(1)
        // Only the URL is printed, as by every other package here. The package builds from
        // Mercurial and not from this tarball, but its hg tag is release-<version> and follows
        // from FREENGINX_VERSION, so the version in this URL is all the package file needs.
        println "https://freenginx.org/download/freenginx-${version}.tar.gz"
    }

    @Override
    String getUrl() {
        return "https://freenginx.org/en/download.html"
    }

    @Override
    String getName() {
        return "freenginx"
    }
}

class SaplingDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // https://github.com/meta/sapling/releases/download/0.2.20261103-145137%2B6282ac56/sapling-0.2.20261103-145137%2B6282ac56-linux-x64.tar.xz
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        // The release also ships linux-arm64, windows-x64 and a macOS bottle.
        def asset = json.assets.find { it.name.endsWith("-linux-x64.tar.xz") }
        if (!asset) throw new RuntimeException("No sapling linux x64 tar.xz found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        // The repository moved from the facebook organisation to meta. The old path answers
        // 301 and Java would follow it, but the canonical owner is asked for directly.
        return "https://api.github.com/repos/meta/sapling/releases/latest"
    }

    @Override
    String getName() {
        return "sapling"
    }
}

class ForgejoDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        // code.forgejo.org runs Forgejo itself, so it answers the same REST API as a Gitea
        // host and /releases/latest is the newest stable one, drafts and pre-releases left out.
        // https://code.forgejo.org/forgejo/forgejo/releases/download/v17.0.0/forgejo-17.0.0-linux-amd64.xz
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name.endsWith("-linux-amd64.xz") }
        if (!asset) throw new RuntimeException("No forgejo linux amd64 xz found in latest release")
        println asset.browser_download_url
        // The systemd unit is fetched by the package on every download, not pinned to a
        // version, so it is printed beside the binary as the second file to expect.
        println "https://codeberg.org/forgejo/forgejo/raw/branch/forgejo/contrib/systemd/forgejo.service"
    }

    @Override
    String getUrl() {
        return "https://code.forgejo.org/api/v1/repos/forgejo/forgejo/releases/latest"
    }

    @Override
    String getName() {
        return "forgejo"
    }
}

class MiseDriverExecute extends DriverExecuteBase implements DriverExecute, Name, Url {
    @Override
    void execute(WebDriver driver) {
        def json = new groovy.json.JsonSlurper().parseText(new URL(getUrl()).text)
        def asset = json.assets.find { it.name ==~ /mise-v\d+\.\d+\.\d+-linux-x64\.tar\.gz/ }
        if (!asset) throw new RuntimeException("No mise linux x64 tar.gz found in latest release")
        println asset.browser_download_url
    }

    @Override
    String getUrl() {
        return "https://api.github.com/repos/jdx/mise/releases/latest"
    }

    @Override
    String getName() {
        return "mise"
    }
}


static void main(String[] args) {
    final OperatingSystem operatingSystem = new OperatingSystem()
    final FilePath geckoDriver = new GeckoDriver(operatingSystem: operatingSystem)
    final Browser browser = resolveBrowser(operatingSystem)
    final RulesRegister rulesRegister = fillWithRules(new RulesRegister())
    final CliArgs cliArgs = new CliArgs().parseArgs(args)
    /*
    def yaml = new Yaml()
    def config = yaml.load(new File(cliArgs.configFile).text)
    */
    try {
        geckoDriver.init()
        browser.init()
        //println "Package name: ${cliArgs.getPackageName()}"
        if (cliArgs.isAll()) {
            rulesRegister.rulesMap.each { entry ->
                def rule = entry.value
                def name = (rule as Name).getName()
                def url = (rule as Url).getUrl()
                try {
                    rule.execute(browser.getDriver())
                } catch (Exception e) {
                    println "❌ Error [${name}] from ${url}: ${e.message}"
                }
            }
        } else {
            cliArgs.getPackageNames().each { name ->
                def rule = requireNonNull(rulesRegister[name], "❌ Missing rule: '${name}'")
                def url = (rule as Url).getUrl()
                try {
                    rule.execute(browser.getDriver())
                } catch (Exception e) {
                    println "❌ Error [${name}] from ${url}: ${e.message}"
                }
            }
        }
    } catch (Exception exception) {
        println "❌ Error: ${exception.message}"
    } finally {
        (browser as Close).close()
    }
}

// Prefer LibreWolf as the crawling browser; fall back to Firefox when it is absent.
static Browser resolveBrowser(OperatingSystem operatingSystem) {
    final Browser librewolf = new Librewolf(operatingSystem: operatingSystem)
    if (new File(librewolf.getPath()).exists()) {
        println "🐺 Using LibreWolf: ${librewolf.getPath()}"
        return librewolf
    }
    final Browser firefox = new Firefox(operatingSystem: operatingSystem)
    println "🦊 LibreWolf not found, using Firefox: ${firefox.getPath()}"
    return firefox
}

static RulesRegister fillWithRules(RulesRegister rulesRegister) {
    fillWithRules(new MavenDriverExecute(), rulesRegister)
    fillWithRules(new JdkDriverExecute(), rulesRegister)
    fillWithRules(new GradleDriverExecute(), rulesRegister)
    fillWithRules(new CmakeDriverExecute(), rulesRegister)
    fillWithRules(new NodeDriverExecute(), rulesRegister)
    fillWithRules(new GroovyDriverExecute(), rulesRegister)
    fillWithRules(new FirefoxDriverExecute(), rulesRegister)
    fillWithRules(new ThunderbirdDriverExecute(), rulesRegister)
    fillWithRules(new SeleniumDriverExecute(), rulesRegister)
    fillWithRules(new GeckodriverDriverExecute(), rulesRegister)
    fillWithRules(new ChromedriverDriverExecute(), rulesRegister)
    fillWithRules(new SbclDriverExecute(), rulesRegister)
    fillWithRules(new InfinispanDriverExecute(), rulesRegister)
    fillWithRules(new GoDriverExecute(), rulesRegister)
    fillWithRules(new JuliaDriverExecute(), rulesRegister)
    fillWithRules(new HsqldbDriverExecute(), rulesRegister)
    fillWithRules(new GrailsDriverExecute(), rulesRegister)
    fillWithRules(new JenkinsDriverExecute(), rulesRegister)
    fillWithRules(new TomcatDriverExecute(), rulesRegister)
    fillWithRules(new NetbeansDriverExecute(), rulesRegister)
    fillWithRules(new PythonDriverExecute(), rulesRegister)
    fillWithRules(new BazelDriverExecute(), rulesRegister)
    fillWithRules(new JanetDriverExecute(), rulesRegister)
    fillWithRules(new H2DriverExecute(), rulesRegister)
    fillWithRules(new ArgoDriverExecute(), rulesRegister)
    fillWithRules(new MITMProxyDriverExecute(), rulesRegister)
    fillWithRules(new SolrDriverExecute(), rulesRegister)
    fillWithRules(new LibreOfficeDriverExecute(), rulesRegister)
    fillWithRules(new MvndDriverExecute(), rulesRegister)
    fillWithRules(new CmDriverExecute(), rulesRegister)
    fillWithRules(new ZeebeDriverExecute(), rulesRegister)
    fillWithRules(new FlowableDriverExecute(), rulesRegister)
    fillWithRules(new Neo4jDriverExecute(), rulesRegister)
    fillWithRules(new OpensearchDriverExecute(), rulesRegister)
    fillWithRules(new OpensearchDashboardDriverExecute(), rulesRegister)
    fillWithRules(new GitFlowNextDriverExecute(), rulesRegister)
    fillWithRules(new GraphvizDriverExecute(), rulesRegister)
    fillWithRules(new InnosetupDriverExecute(), rulesRegister)
    fillWithRules(new ElixirDriverExecute(), rulesRegister)
    fillWithRules(new NsisDriverExecute(), rulesRegister)
    fillWithRules(new IdeaDriverExecute(), rulesRegister)
    fillWithRules(new PycharmDriverExecute(), rulesRegister)
    fillWithRules(new ClionDriverExecute(), rulesRegister)
    fillWithRules(new LibrewolfDriverExecute(), rulesRegister)
    fillWithRules(new GreenMailDriverExecute(), rulesRegister)
    fillWithRules(new NginxDriverExecute(), rulesRegister)
    fillWithRules(new KeycloakDriverExecute(), rulesRegister)
    fillWithRules(new OpenbaoDriverExecute(), rulesRegister)
    fillWithRules(new NinjaDriverExecute(), rulesRegister)
    fillWithRules(new LiquibaseDriverExecute(), rulesRegister)
    fillWithRules(new PgjdbcDriverExecute(), rulesRegister)
    fillWithRules(new DerbyDriverExecute(), rulesRegister)
    fillWithRules(new SqliteJdbcDriverExecute(), rulesRegister)
    fillWithRules(new TorBrowserDriverExecute(), rulesRegister)
    fillWithRules(new LeanDriverExecute(), rulesRegister)
    fillWithRules(new ElanDriverExecute(), rulesRegister)
    fillWithRules(new GhDriverExecute(), rulesRegister)
    fillWithRules(new GlabDriverExecute(), rulesRegister)
    fillWithRules(new HfDriverExecute(), rulesRegister)
    fillWithRules(new K3sDriverExecute(), rulesRegister)
    fillWithRules(new KubectlDriverExecute(), rulesRegister)
    fillWithRules(new MinikubeDriverExecute(), rulesRegister)
    fillWithRules(new VscodeDriverExecute(), rulesRegister)
    fillWithRules(new OpentofuDriverExecute(), rulesRegister)
    fillWithRules(new AwscliDriverExecute(), rulesRegister)
    fillWithRules(new CodexDriverExecute(), rulesRegister)
    fillWithRules(new LlamaDriverExecute(), rulesRegister)
    fillWithRules(new OllamaDriverExecute(), rulesRegister)
    fillWithRules(new VllmDriverExecute(), rulesRegister)
    fillWithRules(new BbCliDriverExecute(), rulesRegister)
    fillWithRules(new LFEDriverExecute(), rulesRegister)
    fillWithRules(new ZookeeperDriverExecute(), rulesRegister)
    fillWithRules(new TelegramDriverExecute(), rulesRegister)
    fillWithRules(new JenkinsPluginManagerDriverExecute(), rulesRegister)
    fillWithRules(new FreenginxDriverExecute(), rulesRegister)
    fillWithRules(new SaplingDriverExecute(), rulesRegister)
    fillWithRules(new ForgejoDriverExecute(), rulesRegister)
    fillWithRules(new MiseDriverExecute(), rulesRegister)
    return rulesRegister
}

static RulesRegister fillWithRules(DriverExecute driverExecute, RulesRegister rulesRegister) {
    rulesRegister[(driverExecute as Name).getName()] = driverExecute
    return rulesRegister
}
