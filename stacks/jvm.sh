# slickrails stack adapter: JVM (Maven, Gradle). Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh).
jvm_detect() { [ -f "$1/pom.xml" ] || [ -f "$1/build.gradle" ] || [ -f "$1/build.gradle.kts" ]; }
jvm_typecheck() { :; }
jvm_test() {
  if [ -f "$1/pom.xml" ]; then echo "mvn -q test"
  elif [ -x "$1/gradlew" ]; then echo "./gradlew test"
  else echo "gradle test"; fi
}
jvm_ci() { echo ci-jvm.yml; }
jvm_ci_steps() { echo jvm.yml; }   # its piece of a ci.yml for several stacks (templates/workflows/ci-stacks/)
jvm_audit() { :; }
