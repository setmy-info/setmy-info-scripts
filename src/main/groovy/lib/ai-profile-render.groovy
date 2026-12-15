// Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>
// Usage: groovy ai-profile-render.groovy <profile1> [profile2] ...
// Profile format: name or name:cat1,cat2
// Authentication: JWT_TOKEN (a ready Bearer token), or SMI_SECURITY_JWT_SECRET - the HS256 secret the
// setmy.info Elixir service verifies with, the same variable - from which a 10 minute token is made;
// AI_KNOWLEDGE_APP_TENANT is its optional tenantId claim. Runs anywhere: no file of the API machine.
// Variable overrides: ai.sh in current directory (KEY=VALUE)
// Config: $(smi-etc-location)/ai.conf, $(smi-home-location)/ai.conf (KEY=VALUE)
// Env: AI_KNOWLEDGE_APP_URL overrides config files (default: http://localhost:8800)

import java.util.regex.Matcher
import java.util.regex.Pattern

def vars = new LinkedHashMap<String, String>(System.getenv())

def loadKeyValueFile = { File f ->
    if (f.exists()) {
        f.eachLine { line ->
            def trimmed = line.trim()
            if (trimmed && !trimmed.startsWith('#')) {
                def assignment = trimmed.replaceFirst(/^export\s+/, '')
                def eq = assignment.indexOf('=')
                if (eq > 0) {
                    def key = assignment.substring(0, eq).trim()
                    def val = assignment.substring(eq + 1).trim().replaceAll(/^(['"])(.*)\1$/, '$2')
                    vars[key] = val
                }
            }
        }
    }
}

def runCommand = { String cmd ->
    try {
        def proc = cmd.execute()
        proc.waitFor()
        return proc.text.trim()
    } catch (Exception e) {
        return ''
    }
}

def etcDir = runCommand('smi-etc-location')
def homeDir = runCommand('smi-home-location')
if (etcDir) loadKeyValueFile(new File("${etcDir}/ai.conf"))
if (homeDir) loadKeyValueFile(new File("${homeDir}/ai.conf"))

def shFile = new File('ai.sh')
loadKeyValueFile(shFile)

// Environment variables override config files
System.getenv().each { k, v -> vars[k] = v }

def knowledgeAppUrl = vars['AI_KNOWLEDGE_APP_URL'] ?: 'http://localhost:8800'
def jwtToken = vars['JWT_TOKEN'] ?: ''

// Quiet: stdout is profile text only, nothing on stderr; every failure is appended as one line to
// AI_ERROR_FILE, default $(smi-home-location)/ai.err, for later analysis. Never a token or a secret.
def errorFile = new File(vars['AI_ERROR_FILE'] ?: "${homeDir ?: (System.getProperty('user.home') + '/.setmy.info')}/ai.err")
def errorLog = { String message ->
    try {
        errorFile.parentFile?.mkdirs()
        errorFile << "${java.time.Instant.now().truncatedTo(java.time.temporal.ChronoUnit.SECONDS)} ai: ${message}\n"
    } catch (Exception ignored) {
        // an error file that cannot be written is ignored, the output stays clean
    }
}

// HS256 JWT as smi-jwt-create makes it without --key.
def hs256Token = { String secret ->
    def b64 = { byte[] bytes -> Base64.urlEncoder.withoutPadding().encodeToString(bytes) }
    def jsonString = { String v -> '"' + v.replace('\\', '\\\\').replace('"', '\\"') + '"' }
    long now = System.currentTimeMillis().intdiv(1000)
    def jti = new byte[16]
    new java.security.SecureRandom().nextBytes(jti)
    def claims = [
        "\"iat\":${now}",
        "\"exp\":${now + 600}",
        "\"jti\":${jsonString(b64(jti))}",
        "\"sub\":${jsonString(vars['USER'] ?: vars['USERNAME'] ?: 'ai')}"
    ]
    if (vars['AI_KNOWLEDGE_APP_TENANT']) {
        claims << "\"tenantId\":${jsonString(vars['AI_KNOWLEDGE_APP_TENANT'])}"
    }
    def input = b64('{"alg":"HS256","typ":"JWT"}'.getBytes('UTF-8')) + '.' +
        b64(('{' + claims.join(',') + '}').getBytes('UTF-8'))
    def mac = javax.crypto.Mac.getInstance('HmacSHA256')
    mac.init(new javax.crypto.spec.SecretKeySpec(secret.getBytes('UTF-8'), 'HmacSHA256'))
    return input + '.' + b64(mac.doFinal(input.getBytes('US-ASCII')))
}

if (!jwtToken && vars['SMI_SECURITY_JWT_SECRET']) {
    if (vars['SMI_SECURITY_JWT_SECRET'].getBytes('UTF-8').length < 32) {
        errorLog('SMI_SECURITY_JWT_SECRET is shorter than 32 bytes, no token made')
    } else {
        jwtToken = hs256Token(vars['SMI_SECURITY_JWT_SECRET'])
    }
}

def varPattern = Pattern.compile(/\$\{([A-Za-z_][A-Za-z0-9_]*)\}/)

def renderContent = { String content ->
    def m = varPattern.matcher(content)
    def sb = new StringBuffer()
    while (m.find()) {
        def val = vars.containsKey(m.group(1)) ? vars[m.group(1)] : m.group(0)
        m.appendReplacement(sb, Matcher.quoteReplacement(val as String))
    }
    m.appendTail(sb)
    return sb.toString()
}

def fetchProfile = { String profileName, List<String> categories ->
    def profileEntry
    if (categories) {
        def catsJson = categories.collect { "\"${it}\"" }.join(',')
        profileEntry = "{\"name\":\"${profileName}\",\"categories\":[${catsJson}]}"
    } else {
        profileEntry = "{\"name\":\"${profileName}\"}"
    }
    def requestBody = "{\"ai\":[${profileEntry}]}"

    // Any failure - no connection, an error answer - is one line on stderr and no output.
    try {
    def url = new URL("${knowledgeAppUrl}/api/ai")
    def connection = url.openConnection() as HttpURLConnection
    connection.setRequestMethod('POST')
    connection.setDoOutput(true)
    connection.setRequestProperty('Content-Type', 'application/json')
    connection.setRequestProperty('Accept', 'text/markdown, */*')
    if (jwtToken) {
        connection.setRequestProperty('Authorization', "Bearer ${jwtToken}")
    }

    connection.outputStream.withWriter('UTF-8') { writer ->
        writer.write(requestBody)
    }

    def responseCode = connection.responseCode
    if (responseCode == 200) {
        return connection.inputStream.getText('UTF-8')
    } else {
        errorLog("${knowledgeAppUrl}/api/ai failed for profile ${profileName}: HTTP ${responseCode}")
        return ''
    }
    } catch (Exception e) {
        errorLog("${knowledgeAppUrl}/api/ai failed for profile ${profileName}: ${e.class.simpleName}: ${e.message}")
        return ''
    }
}

if (args.length == 0) {
    System.err.println 'Usage: ai-profile-render <profile1> [profile2] ...'
    System.exit(1)
}

if (!jwtToken) {
    errorLog('neither JWT_TOKEN nor SMI_SECURITY_JWT_SECRET set, knowledge app skipped')
}

def userHome = System.getProperty('user.home') ?: System.getenv('USERPROFILE') ?: System.getenv('HOME')
def localAiDir = userHome ? new File("${userHome}/.setmy.info/profiles/ai") : null

def defaultRequested = args.any { it.split(':', 2)[0] == 'default' }

args.each { profileArg ->
    def parts = profileArg.split(':', 2)
    def profileName = parts[0]
    def categories = parts.length > 1 ? parts[1].split(',').toList() : []

    // REST first
    if (jwtToken) {
        def content = fetchProfile(profileName, categories)
        if (content) {
            print renderContent(content)
        }
    }

    // Local home folder profile
    if (localAiDir) {
        def localFile = new File(localAiDir, "${profileName}.md")
        if (localFile.exists()) {
            print renderContent(localFile.text)
        }
    }
}

if (!defaultRequested) {
    // REST first
    if (jwtToken) {
        def content = fetchProfile('default', [])
        if (content) {
            print renderContent(content)
        }
    }

    // Local home folder default profile
    if (localAiDir) {
        def localFile = new File(localAiDir, 'default.md')
        if (localFile.exists()) {
            print renderContent(localFile.text)
        }
    }
}
