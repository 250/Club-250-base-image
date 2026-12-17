# https://hub.docker.com/_/php/tags?name=-fpm-alpine
FROM php:8.6.1-fpm-alpine AS prod

# Validate PHP build is 64-bit.
RUN sh -c "[[ $(php -r 'echo PHP_INT_SIZE;') = 8 ]]"

RUN \
	apk add icu icu-dev jemalloc libxslt libxslt-dev libffi libffi-dev libpq libpq-dev gmp gmp-dev \
	# mbregex is deprecated since 8.6.
	&& docker-php-ext-configure mbstring --disable-mbregex \
	&& docker-php-ext-install \
		# mbstring is required by our application.  \
		mbstring \
		# Number formatting in our own application templates requires intl.
		intl \
		# symfony/messenger requires PCNTL for graceful shutdown of queue workers.
		pcntl \
		# Pheanstalk requires sockets extension otherwise it throws SocketException with "Unknown error" (CLUB-250-B6).
		sockets \
		# lorenzo/pinky requires XSL extension.
		xsl \
		# amphp/hpack can benefit from FFI extension.
		ffi \
		# amphp/postgres requires either pecl-pq or ext-pgsql.
		pgsql \
		# Phinx requires pdo_pgsql extension.
		pdo_pgsql \
		# xpaw/steamid requires GMP extension.
		gmp \
	# All dev packages can be removed post-compile, however the main packages cannot.
	&& apk del icu-dev libxslt-dev libffi-dev libpq-dev gmp-dev

# Replace the slow musl allocator.
ENV LD_PRELOAD=libjemalloc.so.2

RUN \
	# Validate jemalloc preloaded.
	ldd `which php` | grep libjemalloc.so.2 && \
	# Install Composer.
	wget https://raw.githubusercontent.com/composer/getcomposer.org/main/web/installer -qO- |\
		php -- --install-dir /usr/local/bin --filename composer

# PHP 8.6's ZTS builds count database waits towards the time limit.
RUN >"$PHP_INI_DIR/conf.d/club250.ini" echo max_execution_time = 60

FROM prod AS dev

COPY --from=ghcr.io/php/pie:bin /pie /usr/local/bin/pie

RUN \
	apk add autoconf gcc libc-dev linux-headers make \
	&& pie install --no-interaction --no-build-tools-check xdebug/xdebug:^3.6@alpha pecl/pcov:dev-develop \
	&& apk del autoconf gcc libc-dev linux-headers make

RUN <<-'.'
	# Remove sticky bit from temp directory so users can share log files on fs.protected_regular systems.
	chmod -t /tmp

	>>/usr/local/etc/php/php-cli.ini echo -n '
		memory_limit=-1
	'

	>>/usr/local/etc/php/conf.d/docker-php-ext-xdebug.ini echo -n '
		xdebug.mode=develop,debug,trace
		xdebug.client_host=host.docker.internal
		xdebug.trace_output_name=trace.%t.%R
		xdebug.log=/tmp/xdebug.log
	'
.
