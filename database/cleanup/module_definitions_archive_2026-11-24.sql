/* === __ShardManagement.fnGetStoreVersionMajorLocal (SQL_SCALAR_FUNCTION) === */


create function [__ShardManagement].[fnGetStoreVersionMajorLocal]()
returns int
as
begin
	return (select StoreVersionMajor from __ShardManagement.ShardMapManagerLocal)
end

GO
/* === __ShardManagement.spAddShardLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spAddShardLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int, 
			@lsmVersionMinorClient int,
			@operationId uniqueidentifier,
			@undo int,
			@shardMapId uniqueidentifier,
			@shardId uniqueidentifier,
			@name nvarchar(50),
			@sm_kind int,
			@sm_keykind int,
			@shardVersion uniqueidentifier,
			@protocol int,
			@serverName nvarchar(128),
			@port int,
			@databaseName nvarchar(128),
			@shardStatus  int,
			@errorMessage nvarchar(max),
			@errorNumber int,
			@errorSeverity int,
			@errorState int,
			@errorLine int,
			@errorProcedure nvarchar(128)
	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'), 
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@operationId = x.value('(@OperationId)[1]', 'uniqueidentifier'),
		@undo = x.value('(@Undo)[1]', 'int'),
		@shardMapId = x.value('(ShardMap/Id)[1]', 'uniqueidentifier'),
		@name = x.value('(ShardMap/Name)[1]', 'nvarchar(50)'),
		@sm_kind = x.value('(ShardMap/Kind)[1]', 'int'),
		@sm_keykind = x.value('(ShardMap/KeyKind)[1]', 'int'),
		@shardId = x.value('(Shard/Id)[1]', 'uniqueidentifier'),
		@shardVersion = x.value('(Shard/Version)[1]', 'uniqueidentifier'),
		@protocol = x.value('(Shard/Location/Protocol)[1]', 'int'),
		@serverName = x.value('(Shard/Location/ServerName)[1]', 'nvarchar(128)'),
		@port = x.value('(Shard/Location/Port)[1]', 'int'),
		@databaseName = x.value('(Shard/Location/DatabaseName)[1]', 'nvarchar(128)'),
		@shardStatus = x.value('(Shard/Status)[1]', 'int')
	from 
		@input.nodes('/AddShardLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @shardMapId is null or @operationId is null or @name is null or @sm_kind is null or @sm_keykind is null or 
		@shardId is null or @shardVersion is null or @protocol is null or @serverName is null or 
		@port is null or @databaseName is null or @shardStatus is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	if exists (
		select 
			ShardMapId
		from
			__ShardManagement.ShardMapsLocal
		where
			ShardMapId = @shardMapId and LastOperationId = @operationId)
		goto Success_Exit;

	begin try
		insert into 
			__ShardManagement.ShardMapsLocal 
			(ShardMapId, Name, MapType, KeyType, LastOperationId)
		values 
			(@shardMapId, @name, @sm_kind, @sm_keykind, @operationId)
	end try
	begin catch
	if (@undo != 1)
	begin
		set @errorMessage = error_message();
		set @errorNumber = error_number();
		set @errorSeverity = error_severity();
		set @errorState = error_state();
		set @errorLine = error_line();
		set @errorProcedure  = isnull(error_procedure(), '-');					
			select @errorMessage = N'Error %d, Level %d, State %d, Procedure %s, Line %d, Message: ' + @errorMessage
			raiserror (@errorMessage, @errorSeverity, 1, @errorNumber, @errorSeverity, @errorState, @errorProcedure, @errorLine);
			rollback transaction; -- To avoid extra error message in response.
			goto Error_UnexpectedError;
	end
	end catch

	begin try
		insert into 
			__ShardManagement.ShardsLocal(
			ShardId, 
			Version, 
			ShardMapId, 
			Protocol, 
			ServerName, 
			Port, 
			DatabaseName, 
			Status,
			LastOperationId)
		values (
			@shardId, 
			@shardVersion, 
			@shardMapId,
			@protocol, 
			@serverName, 
			@port, 
			@databaseName, 
			@shardStatus,
			@operationId)
	end try
	begin catch
	if (@undo != 1)
	begin
		set @errorMessage = error_message();
		set @errorNumber = error_number();
		set @errorSeverity = error_severity();
		set @errorState = error_state();
		set @errorLine = error_line();
		set @errorProcedure  = isnull(error_procedure(), '-');
					
			select @errorMessage = N'Error %d, Level %d, State %d, Procedure %s, Line %d, Message: ' + @errorMessage
			raiserror (@errorMessage, @errorSeverity, 1, @errorNumber, @errorSeverity, @errorState, @errorProcedure, @errorLine);
			rollback transaction; -- To avoid extra error message in response.
			goto Error_UnexpectedError;
	end
	end catch 

	goto Success_Exit;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_UnexpectedError:
	set @result = 53
	goto Exit_Procedure;

Success_Exit:
	set @result = 1
	goto Exit_Procedure;
	
Exit_Procedure:
end

GO
/* === __ShardManagement.spBulkOperationShardMappingsLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spBulkOperationShardMappingsLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int,
			@lsmVersionMinorClient int,
			@operationId uniqueidentifier,
			@operationCode int,
			@undo int,
			@stepsCount int,
			@shardMapId uniqueidentifier,
			@sm_kind int,
			@shardId uniqueidentifier,
			@shardVersion uniqueidentifier

	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'),
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@operationId = x.value('(@OperationId)[1]', 'uniqueidentifier'),
		@undo = x.value('(@Undo)[1]', 'int'),
		@stepsCount = x.value('(@StepsCount)[1]', 'int'),
		@shardMapId = x.value('(ShardMap/Id)[1]', 'uniqueidentifier'),
		@shardId = x.value('(Shard/Id)[1]', 'uniqueidentifier'),
		@shardVersion = x.value('(Shard/Version)[1]', 'uniqueidentifier')
	from 
		@input.nodes('/BulkOperationShardMappingsLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @operationId is null or @stepsCount is null or @shardMapId is null or @shardId is null or @shardVersion is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	if exists (
		select 
			ShardId
		from
			__ShardManagement.ShardsLocal
		where
			ShardMapId = @shardMapId and ShardId = @shardId and Version = @shardVersion and LastOperationId = @operationId)
		goto Success_Exit;

	update __ShardManagement.ShardsLocal
	set
		Version = @shardVersion,
		LastOperationId = @operationId
	where
		ShardMapId = @shardMapId and ShardId = @shardId

	declare	@currentStep xml,
			@stepIndex int = 1,
			@stepType int,
			@stepMappingId uniqueidentifier

	while (@stepIndex <= @stepsCount)
	begin
		select 
			@currentStep = x.query('(./Step[@Id = sql:variable("@stepIndex")])[1]') 
		from 
			@input.nodes('/BulkOperationShardMappingsLocal/Steps') as t(x)

		select
			@stepType = x.value('(@Kind)[1]', 'int'),
			@stepMappingId = x.value('(Mapping/Id)[1]', 'uniqueidentifier')
		from
			@currentStep.nodes('./Step') as t(x)
	
		if (@stepType is null or @stepMappingId is null)
			goto Error_MissingParameters;

		if (@stepType = 1)
		begin
			delete
				__ShardManagement.ShardMappingsLocal
			where
				ShardMapId = @shardMapId and MappingId = @stepMappingId
		end
		else
		if (@stepType = 3)
		begin
			declare @stepMinValue varbinary(128),
					@stepMaxValue varbinary(128),
					@stepMappingStatus int

			select 
				@stepMinValue = convert(varbinary(128), x.value('(Mapping/MinValue)[1]', 'varchar(258)'), 1),
				@stepMaxValue = convert(varbinary(128), x.value('(Mapping/MaxValue[@Null="0"])[1]', 'varchar(258)'), 1),
				@stepMappingStatus = x.value('(Mapping/Status)[1]', 'int')
			from
				@currentStep.nodes('./Step') as t(x)

			if (@stepMinValue is null or @stepMappingStatus is null)
				goto Error_MissingParameters;

			begin try
				insert into
					__ShardManagement.ShardMappingsLocal
					(MappingId, 
					 ShardId, 
					 ShardMapId, 
					 MinValue, 
					 MaxValue, 
					 Status,
					 LastOperationId)
				values
					(@stepMappingId, 
					 @shardId, 
					 @shardMapId, 
					 @stepMinValue, 
					 @stepMaxValue, 
					 @stepMappingStatus,
					 @operationId)
			end try
			begin catch
			if (@undo != 1)
			begin
				declare @errorMessage nvarchar(max) = error_message(),
					@errorNumber int = error_number(),
					@errorSeverity int = error_severity(),
					@errorState int = error_state(),
					@errorLine int = error_line(),
					@errorProcedure nvarchar(128) = isnull(error_procedure(), '-');
					
					select @errorMessage = N'Error %d, Level %d, State %d, Procedure %s, Line %d, Message: ' + @errorMessage
					raiserror (@errorMessage, @errorSeverity, 1, @errorNumber, @errorSeverity, @errorState, @errorProcedure, @errorLine);
					rollback transaction; -- To avoid extra error message in response.
					goto Error_UnexpectedError;
			end
			end catch

			set @stepMinValue = null
			set @stepMaxValue = null
			set @stepMappingStatus = null

		end

		set @stepType = null
		set @stepMappingId = null

		set @stepIndex = @stepIndex + 1
	end

	goto Success_Exit;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_UnexpectedError:
	set @result = 53
	goto Exit_Procedure;

Success_Exit:
	set @result = 1
	goto Exit_Procedure;
	
Exit_Procedure:
end

GO
/* === __ShardManagement.spFindShardMappingByKeyLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spFindShardMappingByKeyLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int,
			@lsmVersionMinorClient int,
			@shardMapId uniqueidentifier,
			@keyValue varbinary(128)

	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'),
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@shardMapId = x.value('(ShardMap/Id)[1]', 'uniqueidentifier'),
		@keyValue = convert(varbinary(128), x.value('(Key/Value)[1]', 'varchar(258)'), 1)
	from 
		@input.nodes('/FindShardMappingByKeyLocal') as t(x)
	
	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @shardMapId is null or @keyValue is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	declare @mapType int

	select 
		@mapType = MapType
	from
		__ShardManagement.ShardMapsLocal
	where
		ShardMapId = @shardMapId

	if (@mapType is null)
		goto Error_ShardMapNotFound;

	if (@mapType = 1)
	begin	
		select
			3, m.MappingId, m.ShardMapId, m.MinValue, m.MaxValue, m.Status, m.LockOwnerId,  -- fields for SqlMapping
			s.ShardId, s.Version, s.ShardMapId, s.Protocol, s.ServerName, s.Port, s.DatabaseName, s.Status -- fields for SqlShard, ShardMapId is repeated here
		from
			__ShardManagement.ShardMappingsLocal m
		join 
			__ShardManagement.ShardsLocal s
		on 
			m.ShardId = s.ShardId
		where
			m.ShardMapId = @shardMapId and 
			m.MinValue = @keyValue
	end
	else
	begin
		select 
			3, m.MappingId, m.ShardMapId, m.MinValue, m.MaxValue, m.Status, m.LockOwnerId,  -- fields for SqlMapping
			s.ShardId, s.Version, s.ShardMapId, s.Protocol, s.ServerName, s.Port, s.DatabaseName, s.Status -- fields for SqlShard, ShardMapId is repeated here
		from 
			__ShardManagement.ShardMappingsLocal m 
		join 
			__ShardManagement.ShardsLocal s 
		on 
			m.ShardId = s.ShardId
		where
			m.ShardMapId = @shardMapId and 
			m.MinValue <= @keyValue and (m.MaxValue is null or m.MaxValue > @keyValue)
	end

	if (@@rowcount = 0)
		goto Error_KeyNotFound;

	set @result = 1
	goto Exit_Procedure;

Error_ShardMapNotFound:
	set @result = 102
	goto Exit_Procedure;

Error_KeyNotFound:
	set @result = 304
	goto Exit_Procedure;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Exit_Procedure:
end

GO
/* === __ShardManagement.spGetAllShardMappingsLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spGetAllShardMappingsLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int, 
			@lsmVersionMinorClient int,
			@shardMapId uniqueidentifier,
			@shardId uniqueidentifier,
			@minValue varbinary(128),
			@maxValue varbinary(128)

	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'),
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@shardMapId = x.value('(ShardMap/Id)[1]', 'uniqueidentifier'),
		@shardId = x.value('(Shard/Id)[1]', 'uniqueidentifier'),
		@minValue = convert(varbinary(128), x.value('(Range[@Null="0"]/MinValue)[1]', 'varchar(258)'), 1),
		@maxValue = convert(varbinary(128), x.value('(Range[@Null="0"]/MaxValue[@Null="0"])[1]', 'varchar(258)'), 1)
	from 
		@input.nodes('/GetAllShardMappingsLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @shardMapId is null or @shardId is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	declare @mapType int

	select 
		@mapType = MapType
	from
		__ShardManagement.ShardMapsLocal
	where
		ShardMapId = @shardMapId

	if (@mapType is null)
		goto Error_ShardMapNotFound;

	declare @minValueCalculated varbinary(128) = 0x,
			@maxValueCalculated varbinary(128) = null

	if (@minValue is not null)
		set @minValueCalculated = @minValue

	if (@maxValue is not null)
		set @maxValueCalculated = @maxValue

	if (@mapType = 1)
	begin	
		select 
			3, m.MappingId, m.ShardMapId, m.MinValue, m.MaxValue, m.Status, m.LockOwnerId,  -- fields for SqlMapping
			s.ShardId, s.Version, s.ShardMapId, s.Protocol, s.ServerName, s.Port, s.DatabaseName, s.Status -- fields for SqlShard, ShardMapId is repeated here
		from 
			__ShardManagement.ShardMappingsLocal m 
			join 
			__ShardManagement.ShardsLocal s 
			on 
				m.ShardId = s.ShardId
		where
			m.ShardMapId = @shardMapId and 
			m.ShardId = @shardId and 
			MinValue >= @minValueCalculated and 
			((@maxValueCalculated is null) or (MinValue < @maxValueCalculated))
		order by 
			m.MinValue
	end
	else
	begin
		select 
			3, m.MappingId, m.ShardMapId, m.MinValue, m.MaxValue, m.Status, m.LockOwnerId,  -- fields for SqlMapping
			s.ShardId, s.Version, s.ShardMapId, s.Protocol, s.ServerName, s.Port, s.DatabaseName, s.Status -- fields for SqlShard, ShardMapId is repeated here
		from 
			__ShardManagement.ShardMappingsLocal m 
			join 
			__ShardManagement.ShardsLocal s 
			on 
				m.ShardId = s.ShardId
		where
			m.ShardMapId = @shardMapId and 
			m.ShardId = @shardId and 
			((MaxValue is null) or (MaxValue > @minValueCalculated)) and 
			((@maxValueCalculated is null) or (MinValue < @maxValueCalculated))
		order by 
			m.MinValue
	end

	set @result = 1
	goto Exit_Procedure;

Error_ShardMapNotFound:
	set @result = 102
	goto Exit_Procedure;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Exit_Procedure:
end

GO
/* === __ShardManagement.spGetAllShardsLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spGetAllShardsLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int,
			@lsmVersionMinorClient int

	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'),
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int')
	from 
		@input.nodes('/GetAllShardsLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	select 
		1, ShardMapId, Name, MapType, KeyType
	from 
		__ShardManagement.ShardMapsLocal

	select 
		2, ShardId, Version, ShardMapId, Protocol, ServerName, Port, DatabaseName, Status 
	from
		__ShardManagement.ShardsLocal

	goto Success_Exit;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Success_Exit:
	set @result = 1
	goto Exit_Procedure;

Exit_Procedure:
end

GO
/* === __ShardManagement.spGetStoreVersionLocalHelper (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spGetStoreVersionLocalHelper]
as
begin
	select
		5, StoreVersionMajor, StoreVersionMinor
	from 
		__ShardManagement.ShardMapManagerLocal
end

GO
/* === __ShardManagement.spKillSessionsForShardMappingLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spKillSessionsForShardMappingLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int,
			@lsmVersionMinorClient int,
			@patternForKill nvarchar(128)

	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'),
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@patternForKill = x.value('(Pattern)[1]', 'nvarchar(128)')
	from 
		@input.nodes('/KillSessionsForShardMappingLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @patternForKill is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	declare @tvKillCommands table (spid smallint primary key, commandForKill nvarchar(10))

	insert into 
		@tvKillCommands (spid, commandForKill) 
	values 
		(0, N'')

	insert into 
		@tvKillCommands(spid, commandForKill) 
		select 
			session_id, 'kill ' + convert(nvarchar(10), session_id)
		from 
			sys.dm_exec_sessions 
		where 
			session_id > 50 and program_name like '%' + @patternForKill + '%'

	declare @currentSpid int, 
			@currentCommandForKill nvarchar(10)

	declare @current_error int

	select top 1 
		@currentSpid = spid, 
		@currentCommandForKill = commandForKill 
	from 
		@tvKillCommands 
	order by 
		spid desc

	while (@currentSpid > 0)
	begin
		begin try
			exec (@currentCommandForKill)

			delete 
				@tvKillCommands 
			where 
				spid = @currentSpid

			select top 1 
				@currentSpid = spid, 
				@currentCommandForKill = commandForKill 
			from 
				@tvKillCommands 
			order by 
				spid desc
		end try
		begin catch
			if (error_number() <> 6106)
				goto Error_UnableToKillSessions;
		end catch
	end

	set @result = 1
	goto Exit_Procedure;
	
Error_UnableToKillSessions:
	set @result = 305
	goto Exit_Procedure;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Exit_Procedure:
end

GO
/* === __ShardManagement.spRemoveShardLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spRemoveShardLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int, 
			@lsmVersionMinorClient int,
			@operationId uniqueidentifier,
			@shardMapId uniqueidentifier,
			@shardId uniqueidentifier

	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'),
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@operationId = x.value('(@OperationId)[1]', 'uniqueidentifier'),
		@shardMapId = x.value('(ShardMap/Id)[1]', 'uniqueidentifier'),
		@shardId = x.value('(Shard/Id)[1]', 'uniqueidentifier')
	from 
		@input.nodes('/RemoveShardLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @operationId is null or @shardMapId is null or @shardId is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	delete from
		__ShardManagement.ShardsLocal 
	where
		ShardMapId = @shardMapId and ShardId = @shardId

	delete from
		__ShardManagement.ShardMapsLocal 
	where
		ShardMapId = @shardMapId

	set @result = 1
	goto Exit_Procedure;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Exit_Procedure:
end

GO
/* === __ShardManagement.spUpdateShardLocal (SQL_STORED_PROCEDURE) === */


create procedure [__ShardManagement].[spUpdateShardLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int, 
			@lsmVersionMinorClient int,
			@operationId uniqueidentifier,
			@shardMapId uniqueidentifier,
			@shardId uniqueidentifier,
			@shardVersion uniqueidentifier,
			@protocol int,
			@serverName nvarchar(128),
			@port int,
			@databaseName nvarchar(128),
			@shardStatus int

	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'),
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@operationId = x.value('(@OperationId)[1]', 'uniqueidentifier'),
		@shardMapId = x.value('(ShardMap/Id)[1]', 'uniqueidentifier'),
		@shardId = x.value('(Shard/Id)[1]', 'uniqueidentifier'),
		@shardVersion = x.value('(Shard/Version)[1]', 'uniqueidentifier'),
		@protocol = x.value('(Shard/Location/Protocol)[1]', 'int'),
		@serverName = x.value('(Shard/Location/ServerName)[1]', 'nvarchar(128)'),
		@port = x.value('(Shard/Location/Port)[1]', 'int'),
		@databaseName = x.value('(Shard/Location/DatabaseName)[1]', 'nvarchar(128)'),
		@shardStatus = x.value('(Shard/Status)[1]', 'int')
	from 
		@input.nodes('/UpdateShardLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @operationId is null or 
		@shardMapId is null or @shardId is null or @shardVersion is null or @shardStatus is null or
		@protocol is null or @serverName is null or @port is null or @databaseName is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	update 
		__ShardManagement.ShardsLocal
	set
		Version = @shardVersion,
		Status = @shardStatus,
		Protocol = @protocol,
		ServerName = @serverName,
		Port = @port,
		DatabaseName = @databaseName,
		LastOperationId = @operationId
	where
		ShardMapId = @shardMapId and ShardId = @shardId

	if (@@rowcount = 0)
		goto Error_ShardDoesNotExist;

	set @result = 1
	goto Exit_Procedure;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_ShardDoesNotExist:
	set @result = 202
	goto Exit_Procedure;

Exit_Procedure:
end

GO
/* === __ShardManagement.spValidateShardLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spValidateShardLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int,
			@lsmVersionMinorClient int,
			@shardMapId uniqueidentifier,
			@shardId uniqueidentifier,
			@shardVersion uniqueidentifier
	select 
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'), 
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@shardMapId = x.value('(ShardMapId)[1]', 'uniqueidentifier'),
		@shardId = x.value('(ShardId)[1]', 'uniqueidentifier'),
		@shardVersion = x.value('(ShardVersion)[1]', 'uniqueidentifier')
	from 
		@input.nodes('/ValidateShardLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @shardMapId is null or @shardId is null or @shardVersion is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	declare @currentShardMapId uniqueidentifier
	
	select 
		@currentShardMapId = ShardMapId 
	from 
		__ShardManagement.ShardMapsLocal
	where 
		ShardMapId = @shardMapId

	if (@currentShardMapId is null)
		goto Error_ShardMapNotFound;

	declare @currentShardVersion uniqueidentifier

	select 
		@currentShardVersion = Version 
	from 
		__ShardManagement.ShardsLocal
	where 
		ShardMapId = @shardMapId and ShardId = @shardId

	if (@currentShardVersion is null)
		goto Error_ShardDoesNotExist;

	if (@currentShardVersion <> @shardVersion)
		goto Error_ShardVersionMismatch;

	set @result = 1
	goto Exit_Procedure;

Error_ShardMapNotFound:
	set @result = 102
	goto Exit_Procedure;

Error_ShardDoesNotExist:
	set @result = 202
	goto Exit_Procedure;

Error_ShardVersionMismatch:
	set @result = 204
	goto Exit_Procedure;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Exit_Procedure:
end

GO
/* === __ShardManagement.spValidateShardMappingLocal (SQL_STORED_PROCEDURE) === */

create procedure [__ShardManagement].[spValidateShardMappingLocal]
@input xml,
@result int output
as
begin
	declare @lsmVersionMajorClient int,
			@lsmVersionMinorClient int,
			@shardMapId uniqueidentifier,
			@mappingId uniqueidentifier

	select
		@lsmVersionMajorClient = x.value('(LsmVersion/MajorVersion)[1]', 'int'),
		@lsmVersionMinorClient = x.value('(LsmVersion/MinorVersion)[1]', 'int'),
		@shardMapId = x.value('(ShardMapId)[1]', 'uniqueidentifier'),
		@mappingId = x.value('(MappingId)[1]', 'uniqueidentifier')
	from
		@input.nodes('/ValidateShardMappingLocal') as t(x)

	if (@lsmVersionMajorClient is null or @lsmVersionMinorClient is null or @shardMapId is null or @mappingId is null)
		goto Error_MissingParameters;

	if (@lsmVersionMajorClient <> __ShardManagement.fnGetStoreVersionMajorLocal())
		goto Error_LSMVersionMismatch;

	declare @currentShardMapId uniqueidentifier
	
	select 
		@currentShardMapId = ShardMapId 
	from 
		__ShardManagement.ShardMapsLocal
	where 
		ShardMapId = @shardMapId

	if (@currentShardMapId is null)
		goto Error_ShardMapNotFound;

	declare @m_status_current int

	select 
		@m_status_current = Status
	from
		__ShardManagement.ShardMappingsLocal
	where
		ShardMapId = @shardMapId and MappingId = @mappingId
			
	if (@m_status_current is null)
		goto Error_MappingDoesNotExist;

	if (@m_status_current <> 1)
		goto Error_MappingIsOffline;

	set @result = 1
	goto Exit_Procedure;

Error_ShardMapNotFound:
	set @result = 102
	goto Exit_Procedure;

Error_MappingDoesNotExist:
	set @result = 301
	goto Exit_Procedure;

Error_MappingIsOffline:
	set @result = 309
	goto Exit_Procedure;

Error_MissingParameters:
	set @result = 50
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Error_LSMVersionMismatch:
	set @result = 51
	exec __ShardManagement.spGetStoreVersionLocalHelper
	goto Exit_Procedure;

Exit_Procedure:
end

GO
/* === dbo.AfterINSERTTrigger (SQL_TRIGGER) === */
CREATE TRIGGER AfterINSERTTrigger on [Batch_Data_Insert]
AFTER INSERT
AS
BEGIN
	DECLARE @custno varchar(500);
SELECT @custno = customer_no from INSERTED;
UPDATE Batch_Data_Insert SET Risk_Level = (CASE WHEN Risk_Level=3 THEN '1' WHEN Risk_Level IN (0,1) THEN '3' ELSE Risk_Level END) WHERE CUSTOMER_NO in (select customer_no from inserted); 
UPDATE Batch_Data_Insert SET Risk_Level = (CASE WHEN Risk_Level > fccm_rsk_lvl THEN Risk_Level WHEN Risk_Level < fccm_rsk_lvl THEN fccm_rsk_lvl ELSE fccm_rsk_lvl END) WHERE CUSTOMER_NO in (select customer_no from inserted);
UPDATE Batch_Data_Insert SET Risk_Level = (CASE WHEN Risk_Level =1 THEN 'Low' WHEN Risk_Level =2 THEN 'Medium' WHEN Risk_Level=3 THEN 'High' END) WHERE CUSTOMER_NO in (select customer_no from inserted);
update TmX_Transaction_Detail set UDF_Data = (JSON_MODIFY(UDF_Data,'$.RiskScore',(SELECT Risk_Level from Batch_Data_Insert WHERE customer_no=@custno))) where Transaction_Id in (select Transaction_Id from TmX_Customer_Master where customer_code=@custno);
END

GO
/* === dbo.AuditLog_VW (VIEW) === */



CREATE view [dbo].[AuditLog_VW] 
as 
SELECT        al.Log_Id,al.Time_Stamp,al.User_Id,User_Name,al.Role,al.Activity_Type,al.Activity,al.Action,al.Method
FROM            dbo.Audit_Log al LEFT JOIN dbo.TmX_User on al.User_Id=TmX_User.User_Id

GO
/* === dbo.BATCH_PROCEDURE (SQL_STORED_PROCEDURE) === */
CREATE procedure [dbo].[BATCH_PROCEDURE]
as
insert into Batch_Data_Insert (CUSTOMER_NO,Risk_Level,fccm_rsk_lvl) 
select * from openquery([ORASQLINK], 'select distinct a.CUSTOMER_NO,a.CUST_RSK_LVL,z.risk_category_key  from CSTM_NEW a INNER JOIN fcc_ob_cust q ON q.applicant_id = a.customer_no INNER JOIN fcc_ob_ra z ON z.REQUEST_ID= q.request_id');



GO
/* === dbo.CBS_REQUEST (SQL_STORED_PROCEDURE) === */
CREATE PROC CBS_REQUEST @CustomerNo nvarchar(50), @TransactionId INT
AS
SELECT 
	txt.Client_Reference_Number AS custNo, 
	txcm.Customer_Name AS custName,
	CASE 
			WHEN json_value(txtd.udf_data, '$.KycParam1') = '4151' AND txt.Transaction_Status_Lkp = 3063 THEN '0'
			WHEN json_value(txtd.udf_data, '$.RiskScore') LIKE 'High' AND txt.Transaction_Status_Lkp = 3063 THEN '1'
			WHEN json_value(txtd.udf_data, '$.RiskScore') LIKE 'Medium' AND txt.Transaction_Status_Lkp = 3063 THEN '2'
			WHEN json_value(txtd.udf_data, '$.RiskScore') LIKE 'Low' AND txt.Transaction_Status_Lkp = 3063 THEN '3'
			ELSE '4'
		END 
	AS riskLevel,
	json_value(txtd.udf_data, '$.TransactionCode') AS kycNo
	FROM 
		TmX_Transaction txt,
		TmX_Transaction_Detail txtd, 
		TmX_Customer_Master txcm 
	WHERE 	txt.Transaction_Id = txcm.Transaction_Id 
		AND	txt.Transaction_Id = txtd.Transaction_Id 
		AND txt.Client_Reference_Number = @CustomerNo
		AND txt.Transaction_Id = @TransactionId
		
GO
/* === dbo.DropWorkflowInbox (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [DropWorkflowInbox] @processId uniqueidentifier   
   
 AS BEGIN
		BEGIN TRAN	
		DELETE FROM dbo.WorkflowInbox WHERE ProcessId = @processId	
		COMMIT TRAN
	END

GO
/* === dbo.DropWorkflowProcess (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [DropWorkflowProcess] @id uniqueidentifier   
   
 AS BEGIN
		BEGIN TRAN
	
		DELETE FROM dbo.WorkflowProcessInstance WHERE Id = @id
		DELETE FROM dbo.WorkflowProcessInstanceStatus WHERE Id = @id
		DELETE FROM dbo.WorkflowProcessInstancePersistence  WHERE ProcessId = @id
	
		COMMIT TRAN
	END

GO
/* === dbo.fn_diagramobjects (SQL_SCALAR_FUNCTION) === */
CREATE FUNCTION [dbo].[fn_diagramobjects] ()  
  RETURNS int 
 WITH 
 EXECUTE AS 'dbo' 
AS BEGIN
		declare @id_upgraddiagrams		int
		declare @id_sysdiagrams			int
		declare @id_helpdiagrams		int
		declare @id_helpdiagramdefinition	int
		declare @id_creatediagram	int
		declare @id_renamediagram	int
		declare @id_alterdiagram 	int 
		declare @id_dropdiagram		int
		declare @InstalledObjects	int

		select @InstalledObjects = 0

		select 	@id_upgraddiagrams = object_id(N'dbo.sp_upgraddiagrams'),
			@id_sysdiagrams = object_id(N'dbo.sysdiagrams'),
			@id_helpdiagrams = object_id(N'dbo.sp_helpdiagrams'),
			@id_helpdiagramdefinition = object_id(N'dbo.sp_helpdiagramdefinition'),
			@id_creatediagram = object_id(N'dbo.sp_creatediagram'),
			@id_renamediagram = object_id(N'dbo.sp_renamediagram'),
			@id_alterdiagram = object_id(N'dbo.sp_alterdiagram'), 
			@id_dropdiagram = object_id(N'dbo.sp_dropdiagram')

		if @id_upgraddiagrams is not null
			select @InstalledObjects = @InstalledObjects + 1
		if @id_sysdiagrams is not null
			select @InstalledObjects = @InstalledObjects + 2
		if @id_helpdiagrams is not null
			select @InstalledObjects = @InstalledObjects + 4
		if @id_helpdiagramdefinition is not null
			select @InstalledObjects = @InstalledObjects + 8
		if @id_creatediagram is not null
			select @InstalledObjects = @InstalledObjects + 16
		if @id_renamediagram is not null
			select @InstalledObjects = @InstalledObjects + 32
		if @id_alterdiagram  is not null
			select @InstalledObjects = @InstalledObjects + 64
		if @id_dropdiagram is not null
			select @InstalledObjects = @InstalledObjects + 128
		
		return @InstalledObjects 
	END

GO
/* === dbo.fnSplitJson2 (SQL_TABLE_VALUED_FUNCTION) === */

CREATE FUNCTION [dbo].[fnSplitJson2] 
( @InputString nvarchar(max)
, @Options nvarchar(1023) = NULL
)  
RETURNS @tbl TABLE
( id int, name nvarchar(255), value nvarchar(max), offset int, length int
, colon int, nested int, errcnt int, msg varchar(8000)
)
AS
/*-------------------------------------------------------------------------------------------------
author: Ric Vander Ark 2007-2009
released under Microsoft Public License (Ms-PL) in August 2009
-------------------------------------------------------------------------------------------------*/
BEGIN 
DECLARE 
  @NestedObjectCount int = 0
, @NestedArrayCount int = 0
, @LENInputString as int
, @removeQuotes bit = 1
, @NestedObject int = 0
, @NestedArray int = 0
, @ValueFlag bit = 0
, @splitChar nchar(1) = ','
, @LTrimFlag bit = 0
, @trimchars nvarchar(20) = NCHAR(9) + NCHAR(10) + NCHAR(13) + NCHAR(32)
, @JsonType int
, @dateStyle int = 121
, @instring bit = 0
, @InObject bit = 0
, @errcount int = 0
, @verbose int = 1
, @InArray bit = 0
, @idStart int = 1
, @idStep int = 1
, @msgcnt int = 0
, @nested int = 0
, @dbase datetime2 = '1970-01-01'
, @debug bit = 0
, @value nvarchar(max) = ''
, @colon int
, @name nvarchar(255)
, @btmp varbinary(255)
, @crlf nchar(2) = NCHAR(13) + NCHAR(10)
, @etx nchar(1) = NCHAR(3)
, @tmp nvarchar(255)
, @msg varchar(8000) = ''
, @sec int
, @c2i int
, @c2 nchar(1)
, @ms int
, @p0 int
, @p1 int
, @p2 int
, @c nchar(1)
, @d datetime2(3) 
, @w int
IF(@Options IS NOT NULL)
BEGIN
	SELECT @dateStyle = CASE WHEN name = 'dateStyle' AND ISNUMERIC(value) = 1 THEN value ELSE @dateStyle END
	, @debug = CASE WHEN name = 'debug' AND ISNUMERIC(value) = 1 THEN value ELSE @debug END
	, @idStart = CASE WHEN name = 'idStart' AND ISNUMERIC(value) = 1 THEN value ELSE @idStart END
	, @idStep = CASE WHEN name = 'idStep' AND ISNUMERIC(value) = 1 THEN value ELSE @idStep END
	, @RemoveQuotes = CASE WHEN name = 'removeQuotes' AND ISNUMERIC(value) = 1 THEN value ELSE @RemoveQuotes END
	, @splitChar = CASE WHEN name = 'splitChar' THEN value ELSE @splitChar END
 	, @verbose = CASE WHEN name = 'verbose' AND ISNUMERIC(value) = 1 THEN value ELSE @verbose END
	FROM dbo.fnSplitJson2(@Options, NULL);
END
IF(@debug= 1)
BEGIN
	INSERT @tbl(id, name, value, offset, length, colon, nested, errcnt, msg)
	VALUES	( ( @idStart - 10), 'version', 'SS2008 V1.0  Aug 2009', -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 9), 'author', 'Ric Vander Ark', -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 8), 'license', 'Microsoft Public License (Ms-PL)', -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 7), 'verbose', CAST(@verbose AS varchar(11)), -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 6), 'splitChar', @splitChar , -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 5), 'removeQuotes', CAST(@removeQuotes AS varchar(11)), -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 4), 'idStep', CAST(@idStep AS varchar(11)), -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 3), 'idStart', CAST(@idStart AS varchar(11)), -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 2), 'debug', CAST(@debug AS varchar(11)), -1, -1, -1, 0, 0, 'Option Debug')
	, ((@idStart - 1), 'dateStyle', CAST(@dateStyle AS varchar(11)), -1, -1, -1, 0, 0, 'Option Debug')
END

SELECT @InputString = REVERSE(STUFF(@InputString, 1, PATINDEX('%[^' + @trimchars + ']%', @InputString)-1,''))
, @InputString = REVERSE(STUFF(@InputString, 1, PATINDEX('%[^' + @trimchars + ']%', @InputString)-1,''));

IF(@InputString IS NULL OR LEN(@InputString) = 0) RETURN;

SELECT @JsonType = CASE WHEN ('{' = LEFT(@InputString, 1) AND '}' = RIGHT(@InputString, 1)) THEN 1
WHEN ('[' = LEFT(@InputString, 1) AND ']' = RIGHT(@InputString, 1)) THEN 2
ELSE 0 END

IF(@JsonType NOT IN (1,2))
BEGIN
	INSERT @tbl(id, name, value, offset, length, colon, nested, errcnt, msg)
	SELECT @idStart, @name, @InputString, -1, -1, -1, 0, 1, 'JSON type could not be determined'
	RETURN;
END
SELECT @InputString = LTRIM(RTRIM(SUBSTRING(@InputString, 2, LEN(@InputString)-2)))
SELECT @InputString = REVERSE(STUFF(@InputString, 1, PATINDEX('%[^' + @trimchars + ']%', @InputString)-1,''))
SELECT @InputString = REVERSE(STUFF(@InputString, 1, PATINDEX('%[^' + @trimchars + ']%', @InputString)-1,''))  + @etx
, @w = 0, @p0 = 1, @p1 = 1, @p2 = 0
, @LENInputString = LEN(@InputString)

WHILE (@p2 <= @LENInputString)
BEGIN
    SELECT @p2 += 1
    SELECT @c = SUBSTRING(@InputString, @p2, 1)
    IF(@LTrimFlag = 1)
    BEGIN
		IF(CHARINDEX(@c, @trimchars) > 0) 
		BEGIN
			SELECT @p0 += 1, @p1 += 1
			CONTINUE;
		END
		SET @LTrimFlag = 0;
    END
    
    IF(@c = '"' AND @NestedArray = 0 AND @NestedObject = 0)
    BEGIN
        IF(@instring = 1)
        BEGIN   
            IF(SUBSTRING(@InputString, @p2 - 1, 1) = '\')
			BEGIN   
				CONTINUE;-- move on to the next
			END
            SELECT @instring = 0;
        END
        ELSE
        BEGIN
            SELECT @instring = 1, @LTrimFlag = 0;
        END
        CONTINUE;
    END
    
    IF(@InString = 0)
	BEGIN
		SELECT @NestedObject += CASE @c WHEN '{' THEN 1 WHEN '}' THEN CASE @NestedObject WHEN 0 THEN 0 ELSE -1 END ELSE 0 END
		, @NestedObjectCount += CASE @c WHEN '{' THEN 1 ELSE 0 END
		, @NestedArray += CASE @c WHEN '[' THEN 1 WHEN ']' THEN CASE @NestedArray WHEN 0 THEN 0 ELSE -1 END ELSE 0 END
		, @NestedArrayCount += CASE @c WHEN '[' THEN 1 ELSE 0 END
	END
    IF(@instring != 0 OR @NestedArray > 0 OR @NestedObject > 0) CONTINUE;

    
    
    IF(@c = '{' AND @InObject = 0)
    BEGIN
        IF(SUBSTRING(@InputString, @p2 - 1, 1) <> '\')
        BEGIN   
             SELECT @InObject = 1, @LTrimFlag = 0;
        END
        CONTINUE;
    END
    IF(@InObject = 1) 
    BEGIN
        IF(@c = '}' AND SUBSTRING(@InputString, @p2 - 1, 1) <> '\')
        BEGIN
            SELECT @InObject = 0;
        END
        CONTINUE;
    END
            
    IF(@c = '[' AND @InArray = 0)
    BEGIN
		IF(SUBSTRING(@InputString, @p2 - 1, 1) <> '\')
		BEGIN   
			SELECT @InArray = 1, @LTrimFlag = 0;
		END
		CONTINUE;
    END
    IF(@InArray = 1) 
    BEGIN
        IF(@c = ']' AND SUBSTRING(@InputString, @p2 - 1, 1) <> '\')
        BEGIN
			SELECT @InArray = 0;
        END
        CONTINUE;
    END
    
    IF(@c = '\')
    BEGIN
		SELECT @c2 = SUBSTRING(@InputString, @p2 + 1, 1), @c2i = ASCII(@c2);
	
		IF(@c2i IN (34,92,98,102,110,114,116)) 
		BEGIN 
			SELECT @value += SUBSTRING(@InputString, @p1, @p2 - @p1)
			+ CASE @c2i 
			WHEN 98 THEN CHAR(8)--  8 'b' backspace 
			WHEN 102 THEN CHAR(12)-- 12 'f' formfeed
			WHEN 110 THEN CHAR(10)-- 10 'n' newline		
			WHEN 114 THEN CHAR(13)-- 13 'r' carriage return
			WHEN 116 THEN CHAR(9)--  9 't' tab (horizontal)
			ELSE @c2 END  -- 34 '"'  92 '\'
			, @p2 += 2 
			, @p1 = @p2;
			CONTINUE; 
		END 

		IF(@c2i = 117) -- 'u' 4 digit hex follows
		BEGIN
 			SELECT @btmp = CONVERT(varbinary(8), SUBSTRING(@InputString, @p2 + 2, 4), 0) -- get hex value
			SELECT @value += SUBSTRING(@InputString, @p1, @p2 - @p1)
			+ NCHAR(
			(CAST( SUBSTRING(@btmp, 1,1) AS int) - 
			CASE WHEN (SUBSTRING(@btmp, 1,1)) <= 0x39 THEN 48 
			WHEN (SUBSTRING(@btmp, 1,1)) <= 0x5A THEN 55 
			ELSE 87 END) * 4096

			+ (CAST( SUBSTRING(@btmp, 3,1) AS int) - 
			CASE WHEN (SUBSTRING(@btmp, 3,1)) <= 0x39 THEN 48 
			WHEN (SUBSTRING(@btmp, 3,1)) <= 0x5A THEN 55 
			ELSE 87 END) * 256
			
			+ (CAST( SUBSTRING(@btmp, 5,1) AS int) - 
			CASE WHEN (SUBSTRING(@btmp, 5,1)) <= 0x39 THEN 48 
			WHEN (SUBSTRING(@btmp, 5,1)) <= 0x5A THEN 55 
			ELSE 87 END)* 16
			
			+ (CAST( SUBSTRING(@btmp, 7,1) AS int) - 
			CASE WHEN (SUBSTRING(@btmp, 7,1)) <= 0x39 THEN 48 
			WHEN (SUBSTRING(@btmp, 7,1)) <= 0x5A THEN 55 
			ELSE 87 END) 
			)
 			SELECT @p2 += 5, @p1 = @p2 + 1; 

			CONTINUE; 
		END 
		
		IF(@c2i = 47) -- '/' interpret \/
		BEGIN 
			IF(SUBSTRING(@InputString, @p2, 7) = '\/DATE(')
			BEGIN
				IF(SUBSTRING(@InputString, @p2 + 20, 3) != ')\/')
				BEGIN
					IF(@verbose > 0)
					BEGIN
						SELECT @w = CHARINDEX(')\/', SUBSTRING(@InputString, @p2, 30), 1) 
						SELECT @msgcnt += 1
						, @msg += @crlf + CAST(@msgcnt as varchar(11)) + ') '
						+ CASE WHEN @w = 0 THEN ' "\/DATE(" found at position ' + CAST(@p2 - @p1 + 1 as varchar(11)) + ' but closing ")\/" was not found.'
						ELSE ' "\/DATE(" found at position' + CAST(@p2 - @p1 + 1 as varchar(11)) + ' but the date is not 13 numeric characters.'
						END
					END
					SELECT @value += SUBSTRING(@InputString, @p1, @p2 - @p1) 
					+ '\/DATE(', @p2 += 7, @p1 = @p2, @errcount += 1 ;
					CONTINUE; 
				END 
				SELECT @tmp = SUBSTRING(@InputString, @p2 + 7, 13)
				IF(ISNUMERIC(@tmp) = 0 )
				BEGIN
					IF(@verbose > 0)
					BEGIN
						SELECT @msgcnt += 1
						, @msg += @crlf + CAST(@msgcnt as varchar(11)) + ') "\/DATE(" found at position ' + CAST(@p2 - @p1 + 1 as varchar(11)) 
						+ '  but the date is not 13 numeric characters.'
						END
					SELECT @value += CASE WHEN @p2=@p1 THEN '' ELSE SUBSTRING(@InputString, @p1, @p2 - @p1) END
					+ '\/DATE(', @p2 += 7, @p1 = @p2, @errcount += 1 ;
					CONTINUE; 
				END
				
				SELECT @sec = CAST(LEFT(@tmp, 10) AS int)
				, @ms = CAST(RIGHT(@tmp, 3) AS int)
				, @tmp = '';
				SELECT @d = DATEADD(millisecond, @ms, DATEADD(second, @sec, @dbase) )
				SET @value += CASE WHEN @p2=@p1 THEN '' ELSE SUBSTRING(@InputString, @p1, @p2 - @p1) END 
				SET @value += CONVERT(nvarchar(50), @d, @dateStyle)
				SELECT @p2 += 22, @p1 = @p2 + 1; 
				
				CONTINUE; 
			END
			
			SELECT @p2 += 2 ; CONTINUE; 	
		END --  @c2i = 47 = '/' interpret \/
		
		IF(@verbose > 0)
		BEGIN
			SELECT @msgcnt += 1, @msg += @crlf 
			+ CAST(@msgcnt as varchar(11)) + ') Unresolved ' + @c + @c2 + ' at position ' + CAST((@p2 - @p1 + 1) as varchar(11))
		END
		SELECT @errcount += 1, @p2 += 2 ; CONTINUE; 
    END -- '\'
    
    IF(@c = @splitChar OR @c = @etx)
    BEGIN
    	IF @NestedObjectCount != 0 AND @verbose > 1
		BEGIN 
			SELECT @msgcnt += 1
			, @msg += @crlf 
			+ CAST(@msgcnt as varchar(11)) + ') ' + CAST(@NestedObjectCount as varchar(11)) + ' nested Object' 
			+ CASE WHEN @NestedObjectCount > 1 then 's' ELSE '' END  + ' found.'
		END
		
		IF @NestedArray != 0
		BEGIN 
			SELECT @errcount += 1
			IF @verbose > 0
			BEGIN
				SELECT @msgcnt += 1
				, @msg += @crlf 
				+ CAST(@msgcnt as varchar(11)) + ') ' + CAST(@NestedArray as varchar(11)) + ' nested Array missing closing ]' 
			END			
		END
		
		IF @NestedObjectCount != 0 AND @verbose > 1
		BEGIN 
			SELECT @msgcnt += 1
			, @msg += @crlf 
			+ CAST(@msgcnt as varchar(11)) + ') ' + CAST(@NestedObjectCount as varchar(11)) + ' nested Object' 
			+ CASE WHEN @NestedObjectCount > 1 then 's' ELSE '' END  + ' found.'
		END

		IF @NestedObject != 0
		BEGIN 
			SELECT @errcount += 1
			IF @verbose > 0
			BEGIN
				SELECT @msgcnt += 1
				, @msg += @crlf 
				+ CAST(@msgcnt as varchar(11)) + ') ' + CAST(@NestedObject as varchar(11)) + ' nested Object missing closing ]' 
			END
		END
    
		SELECT @w = @p2 - @p1 -- this removes blank entries
		, @nested = @NestedObjectCount + @NestedArrayCount
		, @msg = CASE WHEN @msgcnt = 0 THEN @msg ELSE CAST(@msgcnt AS varchar(11)) + ' messages. ' + @msg END
		
		IF(@w > 0 OR @name IS NOT NULL)
		BEGIN
			IF(@JsonType = 1 AND @name IS NULL)
			BEGIN
				SELECT @name = SUBSTRING(@InputString, @p1, @w )
				, @value = '' 
			END
			ELSE 
			BEGIN
				SELECT @value += SUBSTRING(@InputString, @p1, @w )
			END
		END
		SELECT @value = REVERSE(STUFF(@value, 1, PATINDEX('%[^' + @trimchars + ']%', @value)-1,''))
		SELECT @value = REVERSE(STUFF(@value, 1, PATINDEX('%[^' + @trimchars + ']%', @value)-1,'')) 
		
		IF(@RemoveQuotes <> 0)
		BEGIN
			IF(LEFT(@name, 1) = '"' AND RIGHT(@name, 1) = '"')
			BEGIN
				SELECT @name = REPLACE(SUBSTRING(@name, 2, LEN(@name) - 2), '\"', '"')
			END
			IF(LEFT(@value, 1) = '"' AND RIGHT(@value, 1) = '"')
			BEGIN
				SELECT @value = REPLACE(SUBSTRING(@value, 2, LEN(@value) - 2), '\"', '"')
			END
		
		END
		
		INSERT @tbl(id, name, value, offset, length, colon, nested, errcnt, msg)
		SELECT @idStart, @name, @value, @p0, (@p2 - @p0), @colon, @nested, @errcount, @msg
		SELECT @idStart += @idStep
		, @p1 = @p2 + 1, @p0 = @p1, @name = NULL, @value = '' , @ValueFlag = 0, @InArray = 0, @InObject = 0
		, @LTrimFlag = 1, @colon = null, @nested = 0, @errcount = 0, @msg = '', @msgcnt = 0
	, @NestedObjectCount = 0, @NestedArrayCount = 0
	, @NestedObject = 0, @NestedArray = 0;

		CONTINUE;       
    END
    
    IF(@c = ':' AND @JsonType = 1 AND @ValueFlag = 0)
    BEGIN
        SELECT @name = SUBSTRING(@InputString, @p1, @p2-@p1)
		SELECT @name = REVERSE(STUFF(@name, 1, PATINDEX('%[^' + @trimchars + ']%', @name)-1,''))
		SELECT @name = REVERSE(STUFF(@name, 1, PATINDEX('%[^' + @trimchars + ']%', @name)-1,'')) 
        SELECT @colon = @p2 - @p0 + 1, @ValueFlag = 1
        , @LTrimFlag = 1, @p1 = @p2 + 1;
        CONTINUE;
    END
END

RETURN 
END

GO
/* === dbo.Get_Child_Locations_From_Parent (SQL_INLINE_TABLE_VALUED_FUNCTION) === */

Create FUNCTION [dbo].[Get_Child_Locations_From_Parent]
(@Id int)       
RETURNS TABLE
AS


--DECLARE @Id int = 3

RETURN (
	WITH cte AS 
	 (
		  SELECT a.Location_ID, a.Parent_Location_Id, a.Location_Name
		  FROM Tmx_Location a
		  WHERE Location_ID = @Id
		  UNION ALL
		  SELECT a.Location_ID, a.Parent_Location_Id, a.Location_Name
		  FROM Tmx_Location a JOIN cte c ON a.Parent_Location_Id = c.Location_ID
	  )
	  select Location_id from cte
)
  --select * from dbo.tmx_location where location_id in (select Location_id from cte)
GO
/* === dbo.GetNMonthSalary (SQL_INLINE_TABLE_VALUED_FUNCTION) === */
Create FUNCTION GetNMonthSalary
                 ( @LastMonthsN int)
RETURNS table
AS
RETURN (
       SELECT Customer_Master_Id, Sum(ss.Salary) Salary FROM dbo.Tmx_Salaries ss
		WHERE ss.Salary_Month_Date between dateadd(mm, -@LastMonthsN, GetDate()) and dateadd(mm, 0, GetDate())
		GROUP BY ss.Customer_Master_Id
       );
GO
/* === dbo.GetRoleFromState (SQL_SCALAR_FUNCTION) === */
CREATE FUNCTION [dbo].[GetRoleFromState](
    @stateName varchar(200)
)
RETURNS varchar(200)
AS 
BEGIN
RETURN (
    Case    
		 when (@stateName)='Draft' then 'Loan Officer'  
		 when (@stateName)='TL Verification' then 'Team Lead'  
		 when (@stateName)='Compliance Officer Verification' then 'Compliance Verification'  
		 when (@stateName)='BM Verification' then 'Branch Manager'  
		 when (@stateName)='Credit Officer' then 'Credit Officer'  
		 when (@stateName)='MIS Verification' then 'MIS'  
		 when (@stateName)='MIS Support Verification' then 'MIS Support'  
		 when (@stateName)='CA' then 'Credit Officer'  
		 when (@stateName)='Credit Officer Manager' then 'Credit Manager'   
		 when (@stateName)='Deviation Approval' then 'Deviation Approval'  
		 when (@stateName)='Loan Approved' then 'Loan Approved'   
		 when (@stateName) ='Credit Officer Bucket' then 'Credit bucket'  
		 when (@stateName) ='CRM Verification' then 'Credit Manager' 
		 when (@stateName) ='COO Verification' then 'COO' 
		 when (@stateName) ='CEO Verification' then 'CEO' 
		 when (@stateName) ='Compliance Verification Second Verification' then 'Compliance Second Verification' 
		 when (@stateName) IS NULL then 'Empty' 
		 else @stateName
	END
 )
END;

GO
/* === dbo.HSCode_Details_Lkp_v (VIEW) === */
CREATE VIEW HSCode_Details_Lkp_v
AS
SELECT 	ISNULL(t1.Customer_Master_Id, '') AS Customer_Master_Id, 
		ISNULL(t1.Customer_Name, '') AS Customer_Name, 
		ISNULL(t1.Transaction_Month, '') AS Transaction_Month, 
		ISNULL(t1.HS_Code, '') AS HS_Code, 
		ISNULL(t1.HS_Code_Description, '') AS HS_Code_Description, 
		ISNULL(t1.Goods_Description, '') AS Goods_Description, 
		ISNULL(t1.Unit_of_Measurement, '') AS Unit_of_Measurement, 
		ISNULL(t1.Country_of_Origin, '') AS Country_of_Origin, 
		ISNULL(t1.Unit_Value, '') AS Unit_Value, 
		ISNULL(t1.Currency, '') AS Currency,
		ISNULL((SELECT [Customs Duty] from Table2Lkup WHERE [PCT Code] = t1.[HS_Code]),'') as 'Customs_Duty',
		ISNULL((SELECT [Conditions] from Table2Lkup WHERE [PCT Code] = t1.[HS_Code]),'') as 'Conditions',
		ISNULL((SELECT [Type] from Table2Lkup WHERE [PCT Code] = t1.[HS_Code]),'') as 'Type'
FROM HSCode_Details_v t1 WHERE t1.HS_CODE is not null
GO
/* === dbo.HSCode_Details_v (VIEW) === */
CREATE VIEW HSCode_Details_v
AS
-- Import LC Issuance
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ILF_HScode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ILF_HScode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.ILF_GoodsDesc'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ILF_UOM'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ILF_CntryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.ILF_unitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txbd.UDF_Data, '$.ILF_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeListILF') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.ILFCheckbox') = '1'

UNION ALL

--------------------------------------------------------------------------------------

-- Import Contract Registration
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICR_HSCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICR_HSCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.ICR_GoodsDescription'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICR_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICR_CountryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.ICR_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txbd.UDF_Data, '$.ICR_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList6') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.ICRCheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Import Contract Amendment
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICA_HSCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICA_HSCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.ICA_GoodsDescription'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICA_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICA_CountryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.ICA_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txbd.UDF_Data, '$.ICA_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList7') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.ICACheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Import LC Amendment
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ILA_HSCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ILA_HSCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.ILA_GoodsDescription'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ILA_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ILA_CountryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.ILA_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txbd.UDF_Data, '$.LC_AmendmentCurrency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList9') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.ILACheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Import Drawings
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ID_HSCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ID_HSCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.ID_GoodsDescription'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ID_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ID_CountryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.ID_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.import_drawing_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList12') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.IDCheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Import Contract Drawings
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICD_HSCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICD_HSCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.ICD_GoodsDescription'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICD_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ICD_CountryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.ICD_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.ICD_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeListICD') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.ICDCheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Import Open Account
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IOA_HSCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IOA_HSCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.IOA_GoodsDescription'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IOA_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IOA_CountryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.IOA_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txcm.UDF_Data, '$.Import_Open_AccountCurrency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList11') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.IOACheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Import Advance Payment Performance
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IAPP_hs_code'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IAPP_hs_code'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.IAPP_Description'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IAPP_uomeasure'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IAPP_cntryoforigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.IAPP_unitpp'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txbd.UDF_Data, '$.IAPP_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList4') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.IAPPCheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Import Advance Payment
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IAP_HSCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IAP_HSCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.IAP_GoodsDescription'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IAP_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.IAP_CountryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.IAP_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txbd.UDF_Data, '$.IAP_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList13') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.IAPCheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Shipping Guarantee
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.SG_HSCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.SG_HSCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.SG_GoodsDescription'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.SG_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.SG_CountryOfOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.SG_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.shipping_gurantee_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList10') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.SGCheckbox') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Export LC Advising
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ELCF_CodeGoodsCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ELCF_CodeGoodsCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.ELCF_DescriptionGoods'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ELCF_uom'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ELCF_CntryOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.ELCF_unitprice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.ELCF_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList15') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.ELAFCheckboxE') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Export LC Document Lodgement
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDL_HScode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDL_HScode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.EDL_GoodsDescrip'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDL_uom'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDL_CntryOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.EDL_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.EDL_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList20') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.ELALCheckboxF') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Export LC Amendment
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ELCAF_CodeGoodsCode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ELCAF_CodeGoodsCode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.ELCAF_GoodsDescriptionservices'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ELCAF_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.ELCAF_CountryofOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.ELCAF_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.ELCA_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList16') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.ELAMFCheckboxG') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Export Collections
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EOC_Hscode4'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EOC_Hscode4'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.EOC_Gooddescser2'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EOC_UnitsOfMeasurement2'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EOC_Countryofori'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.EOC_UnitPrice4'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.EOC_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList21') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.EOCCheckboxA') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Export Advance Payment
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDP_HScode'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDP_HScode'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.EDP_GoodsDescrip'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDP_uom'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDP_CntryOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.EDP_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.EDP_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList23') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.EAPCheckboxC') = '1'

UNION ALL


--------------------------------------------------------------------------------------

-- Export Advance Payment Performance
SELECT
	txcm.Customer_Master_Id,
	txcm.Customer_Name,
	DATENAME(M, txcm.Created_Date) + ', ' + CAST(DATENAME(yyyy, txcm.Created_Date) as varchar) as 'Transaction_Month',
	(SELECT Hidden_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDPP_HSCODE'), NULL)) AS 'HS_Code',
	(SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDPP_HSCODE'), NULL)) AS 'HS_Code_Description',
    ISNULL(JSON_VALUE(hsCode.value, '$.EDPP_GoodsDescriptionServices'), NULL) AS 'Goods_Description',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDPP_UnitsOfMeasurement'), NULL)) AS 'Unit_of_Measurement',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(hsCode.value, '$.EDPP_CountryofOrigin'), NULL)) AS 'Country_of_Origin',
    ISNULL(JSON_VALUE(hsCode.value, '$.EDPP_UnitPrice'), NULL) AS 'Unit_Value',
    (SELECT Visible_Value FROM TmX_Lookup txl where Lookup_ID = ISNULL(JSON_VALUE(txtd.UDF_Data, '$.EDPP_Currency'), NULL)) AS 'Currency'
FROM 
    TmX_Customer_Master txcm
OUTER APPLY
    OPENJSON(txcm.UDF_Data, '$.TmxHsCodeList17') AS hsCode
LEFT JOIN TmX_Beneficiary_Detail txbd 
ON txcm.Transaction_Id = txbd.Transaction_Id
LEFT JOIN TmX_Transaction_Detail txtd
ON txtd.Transaction_Id = txcm.Transaction_Id
WHERE JSON_VALUE(txtd.UDF_Data, '$.EAPPCheckboxD') = '1';
GO
/* === dbo.RemoveCharSpecialSymbolValue (SQL_SCALAR_FUNCTION) === */

CREATE function [dbo].[RemoveCharSpecialSymbolValue](@str varchar(500))  
returns varchar(500)  
begin  
declare @startingIndex int  
set @startingIndex=0  
while 1=1  
begin  
set @startingIndex= patindex('%[^0-9a-zA-Z.]%',@str)  
if @startingIndex <> 0  
begin  
set @str = replace(@str,substring(@str,@startingIndex,1),'')  
end  
else break;  
end  
return @str  
end
GO
/* === dbo.SA_Employee_Summary_VW (VIEW) === */
CREATE VIEW [dbo].[SA_Employee_Summary_VW]  
as
Select 
tcm.Customer_Name as Full_Name,
tcm.National_Identifier_Value,
tcm.Customer_Master_Id as Employee_Id,
FLOOR(DATEDIFF(DAY, txp.Person_Date_Of_Birth, GetDate() ) / 365.25) AS Age,
IsNull(LastSalary.Salary,0) as Last_Salary,
IsNull(outstandingList.OutStanding_Amount,0) as Outstanding_Amount,
(IsNull(LastSixSalary.Salary,0)/6) as Avg_Six_Month_Salary,
IsNull(cLoans.Number_Of_Loans,0) as Last_Two_Months_Loan_Count
from 
dbo.TmX_Customer_Master tcm
inner join dbo.Tmx_Customer_Detail tcd on tcm.Customer_Master_Id = tcd.Customer_Master_Id and tcm.Effective_Start_Date <= GETUTCDATE() AND tcm.Effective_End_Date >= GETUTCDATE()
inner join dbo.Tmx_Person txp on txp.Person_Id = tcd.Person_Id
Inner JOIN dbo.TmX_Lookup lkp ON tcm.National_ID_Type_Lkp = lkp.Lookup_ID and tcm.Is_SA_User = 1
left join (Select * from GetNMonthSalary(1)) LastSalary on LastSalary.Customer_Master_Id = tcm.Customer_Master_Id 
left join (Select * from GetNMonthSalary(6)) LastSixSalary on LastSixSalary.Customer_Master_Id = tcm.Customer_Master_Id 
Left join (Select Sum(Total_Amount) as Outstanding_Amount,Customer_Master_Id from dbo.TmX_Smart_Advance 
where Status_Lkp_Id in (select lookup_id from dbo.TmX_Lookup where lookup_type ='ADVANCE_STATUS' and hidden_value like 'OUTSTANDING')
GROUP by Customer_Master_Id) as outstandingList on outstandingList.Customer_Master_Id = tcm.Customer_Master_Id
Left join (SELECT count(1) as Number_Of_Loans,Customer_Master_Id FROM Tmx_Smart_advance  WHERE Date >= DATEADD(MONTH, -2, GETDATE())  Group by Customer_Master_Id
) cLoans on cLoans.Customer_Master_Id = tcm.Customer_Master_Id
GO
/* === dbo.sp_alterdiagram (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_alterdiagram] @diagramname sysname , @owner_id int  = null , @version int , @definition varbinary(max)   
 WITH 
 EXECUTE AS 'dbo'  
 AS BEGIN
		set nocount on
	
		declare @theId 			int
		declare @retval 		int
		declare @IsDbo 			int
		
		declare @UIDFound 		int
		declare @DiagId			int
		declare @ShouldChangeUID	int
	
		if(@diagramname is null)
		begin
			RAISERROR ('Invalid ARG', 16, 1)
			return -1
		end
	
		execute as caller;
		select @theId = DATABASE_PRINCIPAL_ID();	 
		select @IsDbo = IS_MEMBER(N'db_owner'); 
		if(@owner_id is null)
			select @owner_id = @theId;
		revert;
	
		select @ShouldChangeUID = 0
		select @DiagId = diagram_id, @UIDFound = principal_id from dbo.sysdiagrams where principal_id = @owner_id and name = @diagramname 
		
		if(@DiagId IS NULL or (@IsDbo = 0 and @theId <> @UIDFound))
		begin
			RAISERROR ('Diagram does not exist or you do not have permission.', 16, 1);
			return -3
		end
	
		if(@IsDbo <> 0)
		begin
			if(@UIDFound is null or USER_NAME(@UIDFound) is null) -- invalid principal_id
			begin
				select @ShouldChangeUID = 1 ;
			end
		end

		-- update dds data			
		update dbo.sysdiagrams set definition = @definition where diagram_id = @DiagId ;

		-- change owner
		if(@ShouldChangeUID = 1)
			update dbo.sysdiagrams set principal_id = @theId where diagram_id = @DiagId ;

		-- update dds version
		if(@version is not null)
			update dbo.sysdiagrams set version = @version where diagram_id = @DiagId ;

		return 0
	END

GO
/* === dbo.sp_application_status_report (SQL_STORED_PROCEDURE) === */
  
CREATE PROCEDURE [dbo].[sp_application_status_report]  
(  
@States varchar(500)  
)  
AS  
BEGIN  
  
  
SELECT   
* INTO #Temp  
FROM (  
  SELECT   
  (select usr2.first_name+' ' + isnull (usr2.Middle_Name+' ','')+usr2.last_name+' ('+usr2.Email_Address+')'   
  from tmx_user usr2 where usr2.User_Id=txu.User_ID) UserName,  
  wpth.TransitionTime,  
  wpth.ProcessId,  
  wpth.IsFinalised AS IsFinal  
    ,wpth.ToStateName AS CurrentState  
    ,wpth.TransitionClassifier AS TransitionType  
    FROM dbo.WorkflowProcessTransitionHistory wpth  
 INNER JOIN (SELECT MAX(iwpth.TransitionTime) AS transitionTime,iwpth.ProcessId FROM dbo.WorkflowProcessTransitionHistory iwpth GROUP BY iwpth.ProcessId  
    )temp1 ON wpth.TransitionTime = temp1.TransitionTime AND wpth.ToStateName IN (SELECT * FROM SPLIT_STRING(@States,','))  
 LEFT JOIN dbo.WorkflowInbox wi ON  wi.ProcessId = wpth.ProcessId  
 LEFT JOIN dbo.TmX_User txu ON wi.IdentityId = txu.User_ID  
) combined  
  
  
  
SELECT * FROM (  
SELECT t.UserName AS Assignee,t.TransitionTime AS TransitionTime, t.ProcessId AS ProcessId, t.CurrentState AS Status  
,txla.Loan_Application_Number AS ApplicationNumber, txcb.Branch_Name AS BranchName , txla.Requested_Loan_Amount AS RequestedAmount  
FROM #Temp t   
INNER JOIN dbo.TmX_Loan_Application txla ON t.ProcessId = txla.Process_Instance_Id  
INNER JOIN dbo.TmX_Company_Branch txcb ON txla.Company_Branch_Id = txcb.Company_Branch_Id  
  
UNION  
  
SELECT t.UserName AS Assignee,t.TransitionTime AS TransitionTime, t.ProcessId AS ProcessId, t.CurrentState AS Status  
,txaa.Account_Application_Number AS ApplicationNumber, txcb.Branch_Name AS BranchName,NULL AS RequestedAmount  
FROM #Temp t   
INNER JOIN dbo.TmX_Account_Application txaa ON t.ProcessId = txaa.Process_Instance_Id  
INNER JOIN dbo.TmX_Company_Branch txcb ON txaa.Company_Branch_Id = txcb.Company_Branch_Id  
)final ORDER BY TransitionTime  
  
DROP TABLE #Temp  
  
END

GO
/* === dbo.SP_Attached_Application_Details (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[SP_Attached_Application_Details]
(
@AccountAppId int = null,
    @LoanAppId int = NULL
)
AS
BEGIN

    IF(@AccountAppId IS NULL AND @LoanAppId IS null) -- Default case
    BEGIN
	   SET @AccountAppId = 0
    END

    IF(@AccountAppId IS NOT null)
    BEGIN
	   SELECT txaa.Primary_Account_App_Id AS Primary_Application_Id, 
	   --Application Fields
	   txaapp.Account_Application_ID AS Application_Id, txaapp.Account_Application_Number AS Application_Number, txaapp.Business_Owner_Lkp, txaapp.Account_Type_Lkp, txaapp.IBAN, txaapp.Product_Id, txaapp.Account_Name, txaapp.Account_Name_2, txaapp.Account_Short_Title, txaapp.Account_Opening_Request_Date, txaapp.Account_Officer_Lkp, txaapp.Zakat_Exemption, txaapp.Fiqa_Lkp, txaapp.Charge_Exempt, txaapp.Cash_Tax_Exempt, txaapp.Operating_Inst_1_Lkp, txaapp.Operating_Inst_2, txaapp.Filer_Account, txaapp.Pensioner_Account, txaapp.Cheque_Book_Leaves_Lkp, txaapp.E_Statement, txaapp.E_Statement_Frequency, txaapp.Sms_Alerts, txaapp.Account_Number, txaapp.Company_Branch_Id, txaapp.Status,  txaapp.Relationship_Manager_Id, txaapp.Employee_Number, txaapp.RequestBranchCode, txaapp.RequestInitiatedBy, txaapp.Application_Status_Lkp, txaapp.Cell_Company, txaapp.Cheque_Book, txaapp.Debit_Card, txaapp.Initial_Deposit, txaapp.Initial_Deposit_Amount, txaapp.Personal_Banker, txaapp.Request_Branch_Lkp, txaapp.No_Of_Joint_Account_Holders, txaapp.IOM_Approval_Lkp, txaapp.Physical_Documents_Received_Lkp,
	   --Customer Master Fields
	   txcm.Customer_Master_Id, txcm.Customer_Code, txcm.Customer_Title, txcm.Customer_Name, txcm.Customer_Type_Lkp, txcm.Customer_Classification_Lkp, txcm.Location_Id, txcm.Multi_Site_Customer_Flag, txcm.National_ID_Type_Lkp, txcm.National_Identifier_Value, txcm.Customer_Status_Lkp, txcm.Account_Application_Id, txcm.Loan_Application_Id, txcm.FATCA_Class_Lkp, txcm.Relationship_Code_Lkp, txcm.Customer_Segment_Lkp, txcm.Customer_Sub_Segment_Lkp, txcm.Entity_Type_Lkp, txcm.Same_As_Above_Lkp, txcm.ETB_Flag, txcm.udf_data, txcm.NTI_Flag, txcm.FRMU_Status, txcm.SLS_Status, txcm.neg_customer, txcm.neg_area
	   FROM dbo.TmX_Attached_Application txaa 
	   INNER JOIN dbo.TmX_Account_Application txaapp ON txaa.Secondary_Account_App_Id = txaapp.Account_Application_ID AND txaa.Primary_Account_App_Id  = @AccountAppId
	   LEFT JOIN dbo.TmX_Customer_Master txcm ON txaapp.Account_Application_ID = txcm.Account_Application_Id
    END
    ELSE
    BEGIN
	   IF(@LoanAppId IS NOT null)
	   BEGIN
		  SELECT txaa.Primary_Account_App_Id AS Primary_Application_Id,
		  --Application Fields
		  txla.Loan_Product_Id, txla.Loan_Application_ID AS Application_Id, txla.Loan_Application_Number AS Application_Number,txla.Client_Reference_Number, txla.Loan_Application_Date, txla.Requested_Loan_Amount, txla.Approved_Loan_Amount, txla.Total_Recieiveable_Amount, txla.Loan_Disbursement_Date, txla.Loan_Maturity_Date, txla.Total_Installments, txla.Installment_Amount, txla.Currency_Id, txla.Insurance_Premium_Amount, txla.Asset_Insurance_Premium_Amount, txla.Application_Status_Lkp, txla.Total_Tenure, txla.Other_Loan_Institute_Name, txla.Other_Loan_Total_Amount, txla.Other_Loan_Usage, txla.Service_Charges, txla.Documentation_Fee, txla.Process_Instance_Id, txla.Loan_Cycle, txla.Channel_Reference_Id, txla.Geofence_Id, txla.Status, txla.Error, txla.Accumulative_Poverty_Score, txla.Accumulated_Credit_Score, txla.Type_Of_Screening_Lkp, txla.Loan_Type, txla.Utilization_Comments, txla.App_Version_Number, txla.Other_Loan_Outstanding_Amount, txla.Total_Loan_Utilization, txla.Previous_Loan_Amount, txla.Other_Loan_Completion_Date, txla.Previous_Psc_Score, txla.Training_Fee, txla.Loan_Purpose, txla.Is_Nominee_Available, txla.MW_Posted_Date, txla.Multiple_Loan_Indicator_Lkp, txla.Loan_Utilization_Check_Lkp, txla.Takaful_Amount,
		  --Customer Master Fields
		  txcm.Customer_Master_Id, txcm.Customer_Code, txcm.Customer_Title, txcm.Customer_Name, txcm.Customer_Type_Lkp, txcm.Customer_Classification_Lkp, txcm.Location_Id, txcm.Multi_Site_Customer_Flag, txcm.National_ID_Type_Lkp, txcm.National_Identifier_Value, txcm.Customer_Status_Lkp, txcm.Account_Application_Id, txcm.Loan_Application_Id, txcm.FATCA_Class_Lkp, txcm.Relationship_Code_Lkp, txcm.Customer_Segment_Lkp, txcm.Customer_Sub_Segment_Lkp, txcm.Entity_Type_Lkp, txcm.Same_As_Above_Lkp, txcm.ETB_Flag, txcm.udf_data, txcm.NTI_Flag, txcm.FRMU_Status, txcm.SLS_Status, txcm.neg_customer, txcm.neg_area

		  FROM dbo.TmX_Attached_Application txaa 
	    INNER JOIN dbo.TmX_Loan_Application txla ON txaa.Secondary_Loan_App_Id = txla.Loan_Application_ID AND txaa.Primary_Loan_App_Id = @LoanAppId
	    LEFT JOIN dbo.TmX_Customer_Master txcm ON txla.Loan_Application_ID = txcm.Loan_Application_Id
	   END
    END

END

GO
/* === dbo.sp_creatediagram (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_creatediagram] @diagramname sysname , @owner_id int  = null , @version int , @definition varbinary(max)   
 WITH 
 EXECUTE AS 'dbo'  
 AS BEGIN
		set nocount on
	
		declare @theId int
		declare @retval int
		declare @IsDbo	int
		declare @userName sysname
		if(@version is null or @diagramname is null)
		begin
			RAISERROR (N'E_INVALIDARG', 16, 1);
			return -1
		end
	
		execute as caller;
		select @theId = DATABASE_PRINCIPAL_ID(); 
		select @IsDbo = IS_MEMBER(N'db_owner');
		revert; 
		
		if @owner_id is null
		begin
			select @owner_id = @theId;
		end
		else
		begin
			if @theId <> @owner_id
			begin
				if @IsDbo = 0
				begin
					RAISERROR (N'E_INVALIDARG', 16, 1);
					return -1
				end
				select @theId = @owner_id
			end
		end
		-- next 2 line only for test, will be removed after define name unique
		if EXISTS(select diagram_id from dbo.sysdiagrams where principal_id = @theId and name = @diagramname)
		begin
			RAISERROR ('The name is already used.', 16, 1);
			return -2
		end
	
		insert into dbo.sysdiagrams(name, principal_id , version, definition)
				VALUES(@diagramname, @theId, @version, @definition) ;
		
		select @retval = @@IDENTITY 
		return @retval
	END

GO
/* === dbo.sp_credit_summary (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_credit_summary]
	@LoanApplicationNumber varchar(50),
	@culture varchar(20)
	--@NationalId bigint
AS

select convert(nvarchar(max),
Case when @culture='ar' and Field_Name='Loan_Application_Number' then N'??? ??? ?????'
     when @culture='ar' and Field_Name='Branch_Name' then N'?????' 
	 when @culture='ar' and Field_Name='Loan_Officer_Name' then N'??? ???? ?????'
	 when @culture='ar' and Field_Name='Repeated_Client' then N'???? ????'
	 when @culture='ar' and Field_Name='Full_Name' then N'????? ??????'
	 when @culture='ar' and Field_Name='Client_Status' then N'???? ??????'
	 when @culture='ar' and Field_Name='Paid_Installments' then N'????? ??????'
	 when @culture='ar' and Field_Name='Last_Loan_Amount' then N'??? ???? ?????'
	 when @culture='ar' and Field_Name='Delay_In_Days' then N'???? ???????'
	 when @culture='ar' and Field_Name='Number_Of_Late_Payments' then N'??? ??????? ????????'
	 when @culture='ar' and Field_Name='Age' then N'???'
	 when @culture='ar' and Field_Name='Marital_Status' then N'?????? ??????????'
	 when @culture='ar' and Field_Name='Spouse_Name' then N'??? ?????'
	 when @culture='ar' and Field_Name='Number_Of_Dependents' then N'??? ????????'
	 when @culture='ar' and Field_Name='Home_Address' then N'????? ??????'
	 when @culture='ar' and Field_Name='Work_Address' then N'????? ?????'
	 when @culture='ar' and Field_Name='Current_Job_Tenure_In_Years' then N'??? ??????'
	 when @culture='ar' and Field_Name='Loan_Product' then N'??? ?????? '
	 when @culture='ar' and Field_Name='Loan_Purpose' then N'???'
	 when @culture='ar' and Field_Name='Related_Relatives_To_Vitas_Staff' then N'??? ??????? ?? ??????'
	 when @culture='ar' and Field_Name='First_Month_Salary' then N'???? ????? ?????'
	 when @culture='en' and Field_Name='First_Month_Salary' then N'Client Monthly Salary 1st Month'
	 when @culture='ar' and Field_Name='Second_Month_Salary' then N'???? ????? ??????'
	 when @culture='en' and Field_Name='Second_Month_Salary' then N'Client Monthly Salary 2nd Month'
	 when @culture='ar' and Field_Name='Third_Month_Salary' then N'???? ????? ??????'
	 when @culture='en' and Field_Name='Third_Month_Salary' then N'Client Monthly Salary 3rd Month'
	 when @culture='ar' and Field_Name='Average_Monthly_Salary_For_Client' then N'????? ???????? ??????'
	 when @culture='ar' and Field_Name='Spouse_Monthly_Salary' then N'???? ????? ??????'
	 when @culture='ar' and Field_Name='Children_Above_Monthly_Salary' then N'???? ????? ??????? ???????'
	 when @culture='en' and Field_Name='Children_Above_Monthly_Salary' then 'Children 18+ Monthly Salary'
	 when @culture='ar' and Field_Name='Total_Other_Sources_Income' then N'????? ????????? ?????? '
	 when @culture='ar' and Field_Name='Monthly_Payment_Of_Existing_Loans' then N'????? ?????? ?????? ???????'
	 when @culture='ar' and Field_Name='House_Monthly_Rent' then N'???? ??????? ??????'
	 when @culture='ar' and Field_Name='Personal_Family_Expenses' then N'???????'
	 when @culture='ar' and Field_Name='Monthly_Payment_Of_Guarantees' then N'?????? ??????? ????????'
	 when @culture='ar' and Field_Name='Revenue_To_Total_Expenses_Ratio' then N'???? ????????? ?????????'
	 when @culture='ar' and Field_Name='Installments_To_Total_Net_Income_Ratio' then N'???? ??? ?????'
	 when @culture='ar' and Field_Name='Debt_Burden_Existing_Loans_Ratio' then N'???? ??? ????? ?????? ???????'
	 when @culture='ar' and Field_Name='Debt_Burden_Adding_The_New_Loan_Ratio' then N'???? ??? ????? ??? ????? ????? ??????'
	 when @culture='ar' and Field_Name='Debt_Burden_Client_And_As_Guarantor_Ratio' then N'???? ??? ????? ?????? ? ??????'
else Field_Name 
End)
AS Field_Name,Value

from 
(
SELECT
convert(nvarchar(200), CASE when txla.Loan_Application_Number IS NULL THEN 0 else txla.Loan_Application_Number END) as Loan_Application_Number,
convert(nvarchar(200), CASE when br.Branch_Name IS NULL then 'Empty' else br.Branch_Name END) as Branch_Name,
convert(nvarchar(200), CASE WHEN (txu.First_Name + ' ' + txu.Last_Name) IS NULL then 'Empty' else (txu.First_Name + ' ' + txu.Last_Name)END) as Loan_Officer_Name,
convert(nvarchar(200), CASE when (select Visible_Value from TmX_Lookup where Lookup_ID=(select JSON_VALUE(tcm.udf_data,'$.ExistingCustomer')) And Lookup_ID IS NOT NULL) IS NULL then 'Empty' else (select Visible_Value from TmX_Lookup where Lookup_ID=(select JSON_VALUE(tcm.udf_data,'$.ExistingCustomer')) And Lookup_ID IS NOT NULL) END ) AS Repeated_Client,
convert(nvarchar(200), CASE when (tp.Person_First_Name + ' ' + (select JSON_VALUE(tcm.udf_data,'$.FatherFirstName')) + ' '+tp.Person_Middle_Name + ' ' + tp.Person_Last_Name) IS NULL then 'Empty' else (tp.Person_First_Name + ' ' + (select JSON_VALUE(tcm.udf_data,'$.FatherFirstName')) + ' '+tp.Person_Middle_Name + ' ' + tp.Person_Last_Name) END ) as Full_Name,
convert(nvarchar(200), CASE when tcel.Client_Status IS NULL then 'Empty' else tcel.Client_Status END) as Client_Status,
convert(nvarchar(200), CASE when tcel.Paid_Installment IS null then 0 else tcel.Paid_Installment END) as Paid_Installments,
convert(nvarchar(200), CASE when (select JSON_VALUE(tcel.udf_data,'$.LastLoanAmount')) IS NULL then 0 else (select JSON_VALUE(tcel.udf_data,'$.LastLoanAmount')) END ) AS Last_Loan_Amount,
convert(nvarchar(200), CASE when tcel.Delay_In_Days IS NULL then 0 else tcel.Delay_In_Days END) as Delay_In_Days,
convert(nvarchar(200), CASE when tcel.Late_Payment_Count IS NULL then 0 else tcel.Late_Payment_Count END) as Number_Of_Late_Payments,
convert(nvarchar(200), CASE when (select JSON_VALUE(tcm.udf_data,'$.Age')) IS NULL then 0 else (select JSON_VALUE(tcm.udf_data,'$.Age')) END) AS Age,
convert(nvarchar(200), CASE when (select Visible_Value from TmX_Lookup where Lookup_ID=tp.Person_Marital_Status_Lkp and Lookup_Id is not null) IS NULL then 'Empty' else (select Visible_Value from TmX_Lookup where Lookup_ID=tp.Person_Marital_Status_Lkp and Lookup_Id is not null) END) AS Marital_Status,
convert(nvarchar(200), CASE When (select JSON_VALUE(tp.udf_data,'$.SpouseFirstName')) IS NULL then 'Empty' else (select JSON_VALUE(tp.udf_data,'$.SpouseFirstName'))END) AS Spouse_Name,
convert(nvarchar(200), CASE when tp.Family_Members_Count IS NULL Then 0 else tp.Family_Members_Count END) AS Number_Of_Dependents,
convert(nvarchar(200), CASE when (select JSON_VALUE(tcm.udf_data,'$.HomeAddress')) IS NULL then 'Empty' else (select JSON_VALUE(tcm.udf_data,'$.HomeAddress')) END) AS Home_Address,
convert(nvarchar(200), CASE When tppd.Office_Address IS NULL then 'Empty' else tppd.Office_Address END) AS Work_Address,
convert(nvarchar(200), CASE when tppd.Years_Of_Engagement IS NULL then 0 else tppd.Years_Of_Engagement END) AS Current_Job_Tenure_In_Years,
convert(nvarchar(200), CASE when (select Visible_Value from TmX_Lookup where Lookup_ID=(select JSON_VALUE(tcm.udf_data,'$.LoanProduct')) and lookup_id is not null) IS NULL then 'Empty' else (select Visible_Value from TmX_Lookup where Lookup_ID=(select JSON_VALUE(tcm.udf_data,'$.LoanProduct')) and lookup_id is not null) END) AS Loan_Product,
convert(nvarchar(200), CASE when txla.Loan_Purpose IS NULL then 'Empty' else txla.Loan_Purpose END) as Loan_Purpose,
--(select Visible_Value from TmX_Lookup where Lookup_ID=(select JSON_VALUE(tcm.udf_data,'$.RelationWithVitasStaff'))) AS Relation_With_Vitas_Staff,
convert(nvarchar(200), CASE when (select JSON_VALUE(tcm.udf_data,'$.RelationWithVitasStaff')) IS NULL then 'Empty' else (select JSON_VALUE(tcm.udf_data,'$.RelationWithVitasStaff')) END) AS Related_Relatives_To_Vitas_Staff,
convert(nvarchar(200), CASE when (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=2 and Person_Id=tp.Person_ID) IS NULL then 0 else (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=2 and Person_Id=tp.Person_ID) END) as First_Month_Salary,
convert(nvarchar(200), CASE when (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=3 and Person_Id=tp.Person_ID) IS NULL then 0 else (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=3 and Person_Id=tp.Person_ID) END) as Second_Month_Salary,
convert(nvarchar(200), CASE when (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=4 and Person_Id=tp.Person_ID) IS NULL then 0 else (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=4 and Person_Id=tp.Person_ID) END) as Third_Month_Salary,
convert(nvarchar(200), CASE when (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=5 and Person_Id=tp.Person_ID) IS NULL then  0 else (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=5 and Person_Id=tp.Person_ID) END) as Average_Monthly_Salary_For_Client,
convert(nvarchar(200), CASE when (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=8 and Person_Id=tp.Person_ID) IS NULL then 0 else (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=8 and Person_Id=tp.Person_ID) END) as Spouse_Monthly_Salary,
convert(nvarchar(200), CASE when (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=11 and Person_Id=tp.Person_ID)IS NULL then 0 else (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=11 and Person_Id=tp.Person_ID) END ) as Children_Above_Monthly_Salary,
convert(nvarchar(200), CASE when (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=14 and Person_Id=tp.Person_ID) IS NULL then 0 else (select Monthly_Income_Amount from TmX_Person_Income_Detail where Income_Source_Lkp=14 and Person_Id=tp.Person_ID) END ) as Total_Other_Sources_Income,
convert(nvarchar(200), CASE when (select Monthly_Expense_Amount from TmX_Person_Expense_Detail where Expense_Source_Lkp=3 and Person_Id=tp.Person_ID) IS NULL THEN 0 else  (select Monthly_Expense_Amount from TmX_Person_Expense_Detail where Expense_Source_Lkp=3 and Person_Id=tp.Person_ID) END) as Monthly_Payment_Of_Existing_Loans,
convert(nvarchar(200), CASE when (select Monthly_Expense_Amount from TmX_Person_Expense_Detail where Expense_Source_Lkp=1 and Person_Id=tp.Person_ID) IS NULL then 0 else (select Monthly_Expense_Amount from TmX_Person_Expense_Detail where Expense_Source_Lkp=1 and Person_Id=tp.Person_ID) END) as House_Monthly_Rent,
convert(nvarchar(200), CASE when (select Monthly_Expense_Amount from TmX_Person_Expense_Detail where Expense_Source_Lkp=2 and Person_Id=tp.Person_ID) IS NULL THEN 0 else (select Monthly_Expense_Amount from TmX_Person_Expense_Detail where Expense_Source_Lkp=2 and Person_Id=tp.Person_ID) END) as Personal_Family_Expenses,
convert(nvarchar(200), CASE when (select Monthly_Expense_Amount from TmX_Person_Expense_Detail where Expense_Source_Lkp=5 and Person_Id=tp.Person_ID) IS NULL then 0 else (select Monthly_Expense_Amount from TmX_Person_Expense_Detail where Expense_Source_Lkp=5 and Person_Id=tp.Person_ID) END) as Monthly_Payment_Of_Guarantees,
convert(nvarchar(200), CASE when (select JSON_VALUE(tldd.udf_data,'$.RevenuetoTotalExpensesRatio')) IS NULL THEN '0' else (select JSON_VALUE(tldd.udf_data,'$.RevenuetoTotalExpensesRatio'))END) AS Revenue_To_Total_Expenses_Ratio,
convert(nvarchar(200), CASE when (select JSON_VALUE(tldd.udf_data,'$.InstallmentstoTotalNetIncomeRatio')) IS NULL THEN '0' else (select JSON_VALUE(tldd.udf_data,'$.InstallmentstoTotalNetIncomeRatio')) END) AS Installments_To_Total_Net_Income_Ratio,
convert(nvarchar(200), CASE when (select JSON_VALUE(tldd.udf_data,'$.DebtBurdenExistingLoansRatio')) IS NULL then '0' else (select JSON_VALUE(tldd.udf_data,'$.DebtBurdenExistingLoansRatio')) END) AS Debt_Burden_Existing_Loans_Ratio,
convert(nvarchar(200), CASE when (select JSON_VALUE(tldd.udf_data,'$.DebtBurdenAddingtheNewLoanRatio')) IS NULL then '0' else (select JSON_VALUE(tldd.udf_data,'$.DebtBurdenAddingtheNewLoanRatio')) END) AS Debt_Burden_Adding_The_New_Loan_Ratio,
convert(nvarchar(200), CASE when (select JSON_VALUE(tldd.udf_data,'$.DebtBurdenClientandasaGuarantorRatio')) IS NULL then '0' else (select JSON_VALUE(tldd.udf_data,'$.DebtBurdenClientandasaGuarantorRatio')) END) AS Debt_Burden_Client_And_As_Guarantor_Ratio
--tg.*
from Tmx_Loan_Application txla INNER JOIN TmX_Customer_Master tcm on txla.Loan_Application_ID=tcm.Loan_Application_Id
								   INNER JOIN TmX_Customer_Detail tcd on tcm.Customer_Master_Id=tcd.Customer_Master_Id
								   INNER JOIN TmX_Person tp on tp.Person_ID=tcd.Person_ID
								   INNER JOIN TmX_User txu on txla.User_Id=txu.User_ID
								   Inner JOIN TmX_Company_Branch br On txla.Company_Branch_Id=br.Company_Branch_Id
								   INNER JOIN TmX_Customer_Existing_Loan tcel on tcel.Customer_Master_Id=tcm.Customer_Master_Id
								   INNER JOIN TmX_Person_Profession_Detail tppd on tp.Person_ID=tppd.Person_ID
								   INNER JOIN TmX_Loan_Application_DBR_Detail tldd on txla.Loan_Application_ID=tldd.Loan_Application_ID
								   --Inner Join TmX_Loan_Application_To_Guarantor_Mapping tlgm on txla.Loan_Application_ID=tlgm.Loan_Application_ID
								   --Inner Join TmX_Guarantor tg on tlgm.Guarantor_ID=tg.Guarantor_ID
where txla.Loan_Application_Number=@LoanApplicationNumber
) as src
unpivot
(
Value
for field_Name in (src.Loan_Application_Number,src.Branch_Name,src.Loan_Officer_Name,src.Repeated_Client,src.Full_Name,src.Client_Status,src.Paid_Installments,src.Last_Loan_Amount,src.Delay_In_Days,src.Number_Of_Late_Payments,src.Age,src.Marital_Status,src.Spouse_Name,src.Number_Of_Dependents,src.Home_Address,src.Work_Address,src.Current_Job_Tenure_In_Years,src.Loan_Product,src.Loan_Purpose,src.Related_Relatives_To_Vitas_Staff,src.First_Month_Salary,src.Second_Month_Salary,src.Third_Month_Salary,src.Average_Monthly_Salary_For_Client,src.Spouse_Monthly_Salary,Children_Above_Monthly_Salary,Total_Other_Sources_Income,src.Monthly_Payment_Of_Existing_Loans,src.House_Monthly_Rent,src.Personal_Family_Expenses,src.Monthly_Payment_Of_Guarantees,src.Revenue_To_Total_Expenses_Ratio,src.Installments_To_Total_Net_Income_Ratio,src.Debt_Burden_Existing_Loans_Ratio,src.Debt_Burden_Adding_The_New_Loan_Ratio,src.Debt_Burden_Client_And_As_Guarantor_Ratio)
)
as piv 


RETURN 0

GO
/* === dbo.sp_customer_report (SQL_STORED_PROCEDURE) === */

-- 1) The ad-hoc report stored procedure (body captured verbatim from the live
--    DB). One fix over the original: it now accepts an optional @offset
--    parameter. The FE's report runner always sends a timezone "offset"
--    argument, and the original parameterless proc threw
--    "Procedure sp_customer_report has no parameters and arguments were
--    supplied." (HTTP 500). @offset is accepted and ignored.
CREATE   PROCEDURE [dbo].[sp_customer_report]
    @offset INT = NULL
AS
    SELECT ISNULL(json_value(a.UDF_Data, '$.FullLglNm'), '') AS 'Full_Legal_Name',
           a.UDF_Data,
           a.Transaction_Id,
           cm.Customer_Code,
           cm.Customer_Name,
           cm.Created_By
    FROM   TmX_Customer_Master cm
    INNER JOIN TmX_Transaction_Detail a
            ON cm.Transaction_Id = a.Transaction_Id
    ORDER BY 1 DESC;

    RETURN 0;

GO
/* === dbo.sp_daily_credit_report (SQL_STORED_PROCEDURE) === */
CREATE   PROCEDURE [dbo].[sp_daily_credit_report]  
 @BranchId int = NULL,    
 @DecisionDate datetime = NULL,    
 @LoanOfficer nvarchar(100) =NULL,    
 @CreditOfficer nvarchar(100) = NULL,    
  @Decision nvarchar(20)  = NULL  
    
--  @CreditDecisionDate datetime,      
-- @LoanOfficer nvarchar(100),      
-- @offset int,      
-- @ToDate datetime      
AS      
   
 BEGIN  
    
select CONVERT(DATE, a.Decision_date, 101) AS 'DecisionDate', a.branch_name as 'BranchName',a.Loan_Application_Number as 'LoanNumber',    
a.client_name as ClientName,a.guarantor_name as GuarantorName,Credit_officer as CreditOfficer,a.loan_officer as LoanOfficer,    
a.decision as Decision,a.rejectIon_type as "RejectionType", a.rejection_reason as RejectionReason,a.CA_AMOUNT    
as CARecommendedAmount,a.ca_insallment as CARecommendedInstallment,a.Recommended_Loan_Terms as RepaymentTerm,a.ca_before_dbr    
as CADBRBefore, a.CADBRAfter as CADBRAfter,a.credit_rational as CreditRationale   
from (    
SELECT      
loan_recom.Decision_Date,com_br.Branch_Name,loan_app.Loan_Application_Number, tmx_per.Person_First_Name+' '+tmx_per.Person_Last_Name    
as client_name, (select b.Person_First_Name+' '+b.Person_Last_Name    
as guarantor_name from tmx_guarantor a, tmx_person b where a.Person_ID= b.person_id and a.guarantor_id=tmx_gr.Guarantor_ID) Guarantor_name,    
(select usr2.first_name+' ' + isnull (usr2.Middle_Name+' ','')+usr2.last_name+' ('+usr2.Email_Address+')' from tmx_user usr2 where usr2.email_address=    
wf_hist.actor) as Credit_officer    
,(select usr2.first_name+' ' + isnull (usr2.Middle_Name+' ','')+usr2.last_name+' ('+usr2.Email_Address+')' from tmx_user usr2 where usr2.email_address     
in (select top 1 actor from TmX_Workflow_History_VW a where     
a.process_instance_id=wf_hist.Process_Instance_Id and a.from_activity='Draft' and a.To_Activity='TL Verification' and a.Transition='Direct'    
order by a.Transition_Time asc)) as loan_officer,    
(select visible_value from tmx_lookup where lookup_id=loan_recom.Decision_Lkp) as decision,    
JSON_VALUE(loan_dtl.udf_data,'$.CoRejectionTypeLkp') as Rejection_type,JSON_VALUE(loan_dtl.udf_data,'$.CoRejectionReason') as rejection_reason,    
loan_recom.Recommended_Loan_Amount as CA_AMOUNT,JSON_VALUE(tmx_per.udf_data,'$.CAInstallmentAmt') as ca_insallment, loan_recom.Recommended_Loan_Terms,    
JSON_VALUE(tmx_per.udf_data,'$.DBRUdf') as ca_before_dbr,JSON_VALUE(tmx_per.udf_data,'$.DBRUdf') as CADBRAfter,loan_recom.Credit_Rationale as credit_rational    
from dbo.TmX_Loan_Application loan_app inner join TmX_Company_Branch com_br    
on loan_app.Company_Branch_Id=com_br.Company_Branch_Id    
inner join dbo.TmX_Loan_Application_Recommendation loan_recom on loan_app.Loan_Application_ID=loan_recom.Loan_Application_ID    
inner join dbo.TmX_Customer_Master cust_mas on cust_mas.Loan_Application_Id=loan_app.Loan_Application_ID    
inner join dbo.TmX_Customer_Detail cust_dtl on cust_dtl.Customer_Master_Id=cust_mas.Customer_Master_Id    
inner join dbo.TmX_Person tmx_per on tmx_per.Person_ID=cust_dtl.Person_ID    
inner join dbo.TmX_Loan_Application_To_Guarantor_Mapping loan_app_gr on loan_app_gr.Loan_Application_ID=loan_app.Loan_Application_ID    
inner join dbo.TmX_Guarantor tmx_gr on tmx_gr.Guarantor_ID=loan_app_gr.Guarantor_ID    
inner join dbo.TmX_Workflow_History_VW wf_hist on wf_hist.Process_Instance_Id=loan_app.Process_Instance_Id    
inner join dbo.TmX_Loan_Application_Detail loan_dtl on loan_dtl.Loan_Application_Id=loan_app.Loan_Application_ID    
where (com_br.Company_Branch_Id=@BranchId or @Branchid is null) and (loan_recom.Decision_Date=@DecisionDate or @DecisionDate is null)    
and loan_recom.Role_Lkp=4    
and wf_hist.TriggerName='SendTOBM') a    
where (a.loan_officer like '%'+@LoanOfficer+'%' or @LoanOfficer is null) and (a.credit_officer like '%'+@CreditOfficer+'%' or @CreditOfficer is null)    
and (a.decision =@Decision or @Decision is null)    
order by a.Decision_Date desc  
  
END;

GO
/* === dbo.sp_dashboard_branch_account_applications (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_branch_account_applications]
(
@UserId varchar(50),
@StartDate datetime
)
AS
BEGIN

DECLARE @CompanyId int = (SELECT TOP 1 txcb.Company_ID FROM dbo.TmX_Company_Branch txcb INNER JOIN dbo.TmX_Company_Branch_Users_Mapping txcbum ON txcb.Company_Branch_Id = txcbum.Company_Branch_ID AND txcbum.User_Id = @UserId)

SELECT Count(*) AS Accounts, txcb.Branch_Name AS [BranchName] FROM dbo.TmX_Company_Branch txcb 
INNER JOIN dbo.TmX_Account_Application txaa ON txcb.Company_Branch_Id = txaa.Company_Branch_Id AND txcb.Company_Id = @CompanyId 
WHERE txaa.Account_Opening_Request_Date > @StartDate AND txaa.Account_Number IS NOT null
GROUP BY (txcb.Branch_Name)

END

GO
/* === dbo.sp_dashboard_branch_application_status (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_branch_application_status]
(@UserId varchar(50))
AS
BEGIN

DECLARE @CompanyId int = (SELECT TOP 1 txcb.Company_ID FROM dbo.TmX_Company_Branch txcb INNER JOIN dbo.TmX_Company_Branch_Users_Mapping txcbum ON txcb.Company_Branch_Id = txcbum.Company_Branch_ID AND txcbum.User_Id = @UserId)

SELECT 
* INTO #Temp
FROM (
    SELECT txaa.Account_Application_ID AS ApplicationId
    ,txcb.Company_Branch_Id AS BranchId
    ,txcb.Branch_Name AS BranchName
    , wpth.IsFinalised AS IsFinal
    ,wpth.TriggerName AS CurrentState
    ,wpth.TransitionClassifier AS TransitionType
    FROM dbo.TmX_Company_Branch txcb 
    INNER JOIN dbo.TmX_Account_Application txaa ON txcb.Company_Branch_Id = txaa.Company_Branch_Id AND txcb.Company_Id = @CompanyId AND txaa.Account_Opening_Request_Date > DateAdd(year,-1,getDate())
    INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON wpth.ProcessId = txaa.Process_Instance_Id 
    INNER JOIN (SELECT MAX(iwpth.TransitionTime) AS transitionTime,iwpth.ProcessId FROM dbo.WorkflowProcessTransitionHistory iwpth GROUP BY iwpth.ProcessId
    )temp1 ON wpth.TransitionTime = temp1.transitionTime
) combined

DECLARE @TempTable TABLE (BranchId int,BranchName varchar(200), CurrentStatus varchar(100), Number int)

INSERT INTO @TempTable SELECT t.BranchId,t.BranchName,'Rejected' AS Status ,Count(t.ApplicationId)AS Count FROM #Temp t  WHERE t.IsFinal = 1 AND t.TransitionType = 'Reverse' GROUP BY t.BranchId,t.BranchName
INSERT INTO @TempTable  SELECT t.BranchId,t.BranchName,'Completed' AS Status ,Count(t.ApplicationId) AS Count   FROM #Temp t  WHERE t.IsFinal = 1 AND t.TransitionType <> 'Reverse' GROUP BY t.BranchId,t.BranchName
INSERT INTO @TempTable SELECT t.BranchId,t.BranchName,'InProgress' AS Status ,Count(t.ApplicationId) AS Count  FROM #Temp t  WHERE t.IsFinal = 0  GROUP BY t.BranchId,t.BranchName

SELECT * FROM @TempTable tt
PIVOT (max(Number) FOR CurrentStatus IN ([Completed],[InProgress],[Rejected])) AS Count

END

GO
/* === dbo.sp_dashboard_branchwise_descripancies (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_branchwise_descripancies]
(@UserId varchar(50))
AS
    BEGIN
 
DECLARE @CompanyId int = (SELECT TOP 1 txcb.Company_ID FROM dbo.TmX_Company_Branch txcb INNER JOIN dbo.TmX_Company_Branch_Users_Mapping txcbum ON txcb.Company_Branch_Id = txcbum.Company_Branch_ID AND txcbum.User_Id = @UserId)

    SELECT Count(*) AS  Count,
    aggData.BranchName AS BranchName,
    aggData.BranchId AS BranchId
    --,String_AGG(aggData.ApplicationNumber,',') AS ApplicationNumbers
    FROM 
    (
	   SELECT 
	   txaa.Account_Application_Number AS ApplicationNumber
	   ,txcb.Branch_Name AS BranchName
	   ,txcb.Company_Branch_Id AS BranchId 
	   ,Count(txaa.Account_Application_ID) AS RelayTimes
	   FROM dbo.TmX_Company_Branch txcb 
	   INNER JOIN dbo.TmX_Account_Application txaa ON txcb.Company_Branch_Id = txaa.Company_Branch_Id AND txcb.Company_Id = @CompanyId AND txaa.Account_Opening_Request_Date > DateAdd(year,-1,getDate())
	   INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON  wpth.ProcessId = txaa.Process_Instance_Id AND wpth.TransitionClassifier LIKE 'reverse'
	   GROUP BY txaa.Account_Application_Number,txcb.Branch_Name,txcb.Company_Branch_Id
	   ) aggData
    GROUP BY aggData.BranchName,aggData.BranchId

END

GO
/* === dbo.sp_dashboard_chronic_accounts (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_chronic_accounts]
(@UserId varchar(50))
AS
    BEGIN
    DECLARE @CompanyId int = (SELECT TOP 1 txcb.Company_ID FROM dbo.TmX_Company_Branch txcb INNER JOIN dbo.TmX_Company_Branch_Users_Mapping txcbum ON txcb.Company_Branch_Id = txcbum.Company_Branch_ID AND txcbum.User_Id = @UserId)

    SELECT Count(*) AS  Count,
    aggData.BranchName AS BranchName,
    aggData.BranchId AS BranchId
    --,String_AGG(aggData.ApplicationNumber,',') AS ApplicationNumbers
    FROM 
    (
	   SELECT 
	   txaa.Account_Application_Number AS ApplicationNumber
	   ,txcb.Branch_Name AS BranchName
	   ,txcb.Company_Branch_Id AS BranchId 
	   ,Count(txaa.Account_Application_ID) AS RelayTimes
	   FROM dbo.TmX_Company_Branch txcb 
	   INNER JOIN dbo.TmX_Account_Application txaa ON txcb.Company_Branch_Id = txaa.Company_Branch_Id AND txcb.Company_Id = @CompanyId AND txaa.Account_Opening_Request_Date > DateAdd(year,-1,getDate())
	   INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON  wpth.ProcessId = txaa.Process_Instance_Id AND wpth.TransitionClassifier LIKE 'reverse'
	   GROUP BY txaa.Account_Application_Number,txcb.Branch_Name,txcb.Company_Branch_Id
	   HAVING Count(txaa.Account_Application_Number) >= 3
	   ) aggData
    GROUP BY aggData.BranchName,aggData.BranchId

END

GO
/* === dbo.sp_dashboard_chronic_accounts_details (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_chronic_accounts_details]
(@BranchId int)
AS
    BEGIN
SELECT 
	   txaa.Account_Application_Number AS ApplicationNumber
	   ,txcb.Branch_Name AS BranchName
	   ,txcb.Company_Branch_Id AS BranchId 
	   ,txcm.Customer_Name AS CustomerName
	   ,Count(txaa.Account_Application_ID) AS RelayTimes
	   FROM dbo.TmX_Company_Branch txcb 
	   INNER JOIN dbo.TmX_Account_Application txaa ON txcb.Company_Branch_Id = @BranchId AND txaa.Account_Opening_Request_Date > DateAdd(year,-1,getDate())
	   INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON  wpth.ProcessId = txaa.Process_Instance_Id AND wpth.TransitionClassifier LIKE 'reverse'
	   INNER JOIN dbo.TmX_Customer_Master txcm ON txaa.Account_Application_ID = txcm.Account_Application_Id
	   GROUP BY txaa.Account_Application_Number,txcb.Branch_Name,txcb.Company_Branch_Id,txcm.Customer_Name
	   HAVING Count(txaa.Account_Application_Number) >= 3
	   

END

GO
/* === dbo.sp_dashboard_pending_app_details (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_pending_app_details]
(@BranchId int)
AS
BEGIN
DECLARE @ReverseStatus varchar(250) = 'SendBackToRM'

SELECT 
txaa.Account_Application_Number AS ApplicationNumber,
txcm.Customer_Name AS CustomerName,
txlar.Comments
FROM dbo.TmX_Account_Application txaa 
INNER JOIN dbo.TmX_Customer_Master txcm ON txaa.Account_Application_ID = txcm.Account_Application_Id AND txaa.Company_Branch_Id = @BranchId
INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON  wpth.ProcessId = txaa.Process_Instance_Id 
INNER JOIN (SELECT MAX(iwpth.TransitionTime) AS transitionTime,iwpth.ProcessId FROM dbo.WorkflowProcessTransitionHistory iwpth GROUP BY iwpth.ProcessId
)temp1 ON wpth.TransitionTime = temp1.transitionTime AND wpth.TriggerName = @ReverseStatus
LEFT JOIN dbo.TmX_Loan_Application_Remark txlar ON txaa.Account_Application_ID = txlar.Account_Application_ID AND txlar.Action_Type = wpth.TriggerName


END

GO
/* === dbo.sp_dashboard_pending_applications (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_pending_applications]
(@UserId varchar(50))
AS
BEGIN

DECLARE @CompanyId int = (SELECT TOP 1 txcb.Company_ID FROM dbo.TmX_Company_Branch txcb INNER JOIN dbo.TmX_Company_Branch_Users_Mapping txcbum ON txcb.Company_Branch_Id = txcbum.Company_Branch_ID AND txcbum.User_Id = @UserId)
DECLARE @ReverseStatus varchar(250) = 'SendBackToRM'

SELECT txcb.Company_Branch_Id AS BranchId,txcb.Branch_Name AS BranchName,Count(1) AS Count FROM dbo.TmX_Company_Branch txcb 
INNER JOIN dbo.TmX_Account_Application txaa ON txcb.Company_Branch_Id = txaa.Company_Branch_Id AND txcb.Company_Id = @CompanyId
INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON  wpth.ProcessId = txaa.Process_Instance_Id 
INNER JOIN (SELECT MAX(iwpth.TransitionTime) AS transitionTime,iwpth.ProcessId FROM dbo.WorkflowProcessTransitionHistory iwpth GROUP BY iwpth.ProcessId
)temp1 ON wpth.TransitionTime = temp1.transitionTime
AND wpth.TriggerName = @ReverseStatus
GROUP BY txcb.Company_Branch_Id ,txcb.Branch_Name


END

GO
/* === dbo.sp_dashboard_role_application_status (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_role_application_status]
(@UserId varchar(50))
AS
BEGIN

DECLARE @CompanyId int = (SELECT TOP 1 txcb.Company_ID FROM dbo.TmX_Company_Branch txcb INNER JOIN dbo.TmX_Company_Branch_Users_Mapping txcbum ON txcb.Company_Branch_Id = txcbum.Company_Branch_ID AND txcbum.User_Id = @UserId)

SELECT * INTO #Temp FROM (
    SELECT txcb.Company_Branch_Id,txcb.Branch_Name, workflowHistory.FromActivityName AS StateName , Count(*) AS Number
    FROM dbo.TmX_Company_Branch txcb 
	   INNER JOIN dbo.TmX_Account_Application txaa ON txcb.Company_Branch_Id = txaa.Company_Branch_Id AND txcb.Company_Id = @CompanyId AND txaa.Account_Opening_Request_Date > DateAdd(year,-1,getDate())
	   INNER JOIN (SELECT DISTINCT wpth.ProcessId,wpth.FromActivityName FROM dbo.WorkflowProcessTransitionHistory wpth WHERE wpth.TransitionClassifier = 'Direct') workflowHistory
	   ON txaa.Process_Instance_Id = workflowHistory.ProcessId
	   GROUP BY txcb.Company_Branch_Id, txcb.Branch_Name, workflowHistory.FromActivityName
    )combined

SELECT * FROM #Temp t
PIVOT (max(Number) FOR StateName IN ([Draft_For_Review],[Draft_For_Review_2],[Initial_Draft])) AS Count

DROP TABLE #Temp

END

--DECLARE @UserId varchar(50) = 'EE9CCB51-D34F-499D-A5AA-7D9C91B6FC99'

GO
/* === dbo.sp_dashboard_session_history (SQL_STORED_PROCEDURE) === */

CREATE  PROCEDURE [dbo].[sp_dashboard_session_history]    
 @StartDate datetime    
AS   
  
--DECLARE @StartDate datetime='2020-01-22'

SELECT  COUNT(txr.role_name) as No_Of_Users ,
txr.role_name as Role_Name FROM dbo.TmX_Role txr 
INNER JOIN dbo.TmX_User_Role_Mapping txurm ON txr.Role_ID = txurm.Role_Id
INNER JOIN(
SELECT DISTINCT txsh.User_ID FROM dbo.TmX_Session_History txsh 
WHERE  CAST(txsh.LOGIN_DATE AS DATE) >= CAST(@StartDate AS DATE))loggedUsers ON  txurm.User_Id = loggedUsers.User_ID 
GROUP BY txr.role_name

--SELECT  
--rle.role_name as Role_Name,  
--COUNT(CAST(sesn.LOGIN_DATE AS DATE)) as No_Of_Users  
--FROM tmx_session_history sesn  
--joiN TMX_USER US ON US.USER_ID = sesn.user_id  
--join tmx_user_role_mapping urm on urm.user_id = US.user_id  
--join tmx_role rle on rle.role_id = urm.role_id  
--where CAST(sesn.LOGIN_DATE AS DATE) >= CAST(@StartDate AS DATE)  
--group by rle.role_name ,sesn.User_ID

GO
/* === dbo.sp_dashboard_user_applications (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_dashboard_user_applications]
(
@UserId varchar(50),
@CurrentDate datetime
)
AS
BEGIN
DECLARE @WeekDate datetime = DATEADD(week,-1,@CurrentDate),@YearDate datetime = DATEADD(year,-1,@CurrentDate)


SELECT 
* INTO #Temp
FROM 
    (SELECT txla.Loan_application_date AS ApplicationDate, 'Loan' AS ApplicationType 
    From dbo.TmX_Loan_Application txla  
    WHERE txla.User_Id = @UserId AND txla.Loan_Application_Date > @YearDate
    UNION
    SELECT txaa.Account_Opening_Request_Date AS ApplicationDate, 'Account' AS ApplicationType 
    FROM  dbo.TmX_Account_Application txaa 
    WHERE txaa.User_Id = @UserId AND txaa.Account_Opening_Request_Date > @YearDate
    ) combined 
    
    SELECT * From(
    SELECT Count(*) AS Count,Month(#Temp.ApplicationDate) AS Month,Year(#Temp.ApplicationDate) AS Year,#Temp.ApplicationType 
    FROM #Temp
    GROUP BY Month(#Temp.ApplicationDate),Year(#Temp.ApplicationDate),#Temp.ApplicationType
    HAVING Year(@CurrentDate) = Year(#Temp.ApplicationDate)
    ) MonthNYear INNER JOIN (
    SELECT Count(*) AS WeekCount, #Temp.ApplicationType
    FROM #Temp 
    WHERE #Temp.ApplicationDate > @WeekDate
    GROUP BY #Temp.ApplicationType 
    ) WEEKDATA ON MonthNYear.ApplicationType = WEEKDATA.ApplicationType
   
DROP table #Temp

END

GO
/* === dbo.sp_dropdiagram (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_dropdiagram] @diagramname sysname , @owner_id int  = null   
 WITH 
 EXECUTE AS 'dbo'  
 AS BEGIN
		set nocount on
		declare @theId 			int
		declare @IsDbo 			int
		
		declare @UIDFound 		int
		declare @DiagId			int
	
		if(@diagramname is null)
		begin
			RAISERROR ('Invalid value', 16, 1);
			return -1
		end
	
		EXECUTE AS CALLER;
		select @theId = DATABASE_PRINCIPAL_ID();
		select @IsDbo = IS_MEMBER(N'db_owner'); 
		if(@owner_id is null)
			select @owner_id = @theId;
		REVERT; 
		
		select @DiagId = diagram_id, @UIDFound = principal_id from dbo.sysdiagrams where principal_id = @owner_id and name = @diagramname 
		if(@DiagId IS NULL or (@IsDbo = 0 and @UIDFound <> @theId))
		begin
			RAISERROR ('Diagram does not exist or you do not have permission.', 16, 1)
			return -3
		end
	
		delete from dbo.sysdiagrams where diagram_id = @DiagId;
	
		return 0;
	END

GO
/* === dbo.sp_GetLookupByCulture (SQL_STORED_PROCEDURE) === */
    
  
  --EXEC [sp_GetLookupByCulture] @p_culture =null  
-- Create the stored procedure    
    
CREATE PROCEDURE [dbo].[sp_GetLookupByCulture]    
(    
@p_culture varchar(10) = ''    
)    
AS    
    
DECLARE @v_localeId int = 0    
SET @v_localeId = (SELECT TOP 1 Locale_ID FROM tmx_locale WHERE locale_lcid = @p_culture)    
  
SELECT     
txl.Lookup_Id,     
txl.Parent_Lookup_Id,     
txl.Lookup_Type,     
txl.Description,
txl.Lookup_Name,
txl.Hidden_Value,     
txl.User_Editable,     
txl.Sort_Order,     
txl.Tenant_Id,     
(CASE WHEN Isnull(@p_culture,'') = '' OR @p_culture = 'en'   THEN    
txl.Visible_Value    
ELSE txl.Locale_Label    
END    
) as Visible_Value    
    
FROM dbo.TmX_Lookup txl    
LEFT JOIN Tmx_locale tl ON txl.locale_id = tl.locale_Id AND (tl.locale_lcid = @p_culture OR @p_culture ='')    
WHERE txl.Is_Active = 1    
--Exec sp_GetLookupByCulture 'ar'     
  
--SELECT TOP 1000 * from dbo.TmX_Lookup txl  
  
--SELECT * FROM dbo.TmX_Locale txl

GO
/* === dbo.Sp_GetLookupByTypeAndCulture (SQL_STORED_PROCEDURE) === */
-- Create the stored procedure

CREATE PROCEDURE [dbo].[Sp_GetLookupByTypeAndCulture]

@p_lookupType varchar(50),
@p_culture varchar(20)
AS

SELECT 
txl.Lookup_Id,
txl.Parent_Lookup_Id, 
txl.Lookup_Type, 
txl.Description, 
txl.Is_Active, 
txl.Hidden_Value, 
txl.Visible_Value, 
txl.User_Editable, 
txl.Sort_Order, 
txl.Tenant_Id, 

(CASE WHEN @p_culture = '' OR @p_culture = 'en'  THEN
NULL
ELSE txl.Locale_Label END) AS Localized_Label
FROM dbo.TmX_Lookup txl
LEFT JOIN Tmx_locale tl ON txl.locale_id = tl.locale_Id AND (tl.locale_lcid = @p_culture OR @p_culture ='')

WHERE txl.Lookup_Type = @p_lookupType

GO
/* === dbo.sp_GetNextSequenceValueLoanApplicationNumber (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_GetNextSequenceValueLoanApplicationNumber] 
AS 
BEGIN
    SELECT NEXT VALUE FOR dbo.TmX_Loan_Application_Sequence;
END

GO
/* === dbo.sp_GetNextTransactionSequenceNumber (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_GetNextTransactionSequenceNumber] 
AS 
BEGIN
    SELECT NEXT VALUE FOR dbo.TmX_Transaction_Sequence;
END

GO
/* === dbo.sp_GetTabsByCulture (SQL_STORED_PROCEDURE) === */

CREATE  PROCEDURE [dbo].[sp_GetTabsByCulture]
(
@p_culture varchar(10) = ''
)
AS
SELECT tab.Tab_Id,
(CASE WHEN @p_culture = '' OR @p_culture ='en'   THEN
tab.Tab_Name
ELSE tab.Locale_Label 
END
)as Tab_Name,
tab.Description,
tab.Active_Flag,
tab.Hidden_Value
FROM TmX_Tab tab

LEFT JOIN Tmx_locale tl ON tab.locale_id = tl.locale_Id AND (tl.locale_lcid = @p_culture OR @p_culture ='')

GO
/* === dbo.sp_GetTanantFieldsByCulture (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_GetTanantFieldsByCulture]
(
@p_culture varchar(10) = '',
@p_productId int
)
AS

SELECT 
txtfs.Tenant_Field_Setup_Id, 
txtfs.Field_Name, 
txtfs.Field_Label, 
txtfs.Field_Type_Lkp, 
txtfs.Field_Sequence, 
txtfs.Parent_Tenant_Field_Setup_Id, 
txtfs.Field_Table_Name, 
txtfs.Product_Id, 
txtfs.Tab_Id, 
txtfs.Tenant_Id, 
txtfs.Created_By, 
txtfs.Created_Date, 
txtfs.Last_Updated_By, 
txtfs.Last_Updated_Date, 
txtfs.Field_Lookup_Type, 
txtfs.Formula, 
txtfs.Field_Length, 
txtfs.Is_Disabled, 
txtfs.Is_Mandatory, 
txtfs.Allowed_State, 
txtfs.Min_Length, 
txtfs.Visibility,
txtfs.Default_Value,
(CASE WHEN @p_culture = '' OR @p_culture = 'en' THEN txtfs.Field_Label 
ELSE txtfs.Locale_Label 
END
)as Localized_Label 
FROM TmX_Tenant_Field_Setup txtfs

LEFT JOIN Tmx_locale tl ON txtfs.locale_id = tl.locale_Id AND (tl.locale_lcid = @p_culture OR @p_culture ='')

WHERE txtfs.Product_Id = @p_productId;



GO
/* === dbo.sp_guarantor_summary (SQL_STORED_PROCEDURE) === */
Create PROCEDURE [dbo].[sp_guarantor_summary]
	@LoanApplicationNumber varchar(20),
	@culture varchar(20)

AS

Declare @ColumnNames varchar(max) =''
Declare @query nvarchar(max) = ''
Declare @HeaderName nvarchar(max)
Declare @CTest varchar(20)
--Declare @tmp nvarchar(max) = ''
--declare @LoanApplicationNumber nvarchar(max)= ''
--set @LoanApplicationNumber='700003108'
--set @tmp=@LoanApplicationNumber
--print @LoanApplicationNumber


--IF @culture='ar' set @Ctest='true' else set @Ctest='false'

SELECT @HeaderName= ISNULL(@HeaderName + ',','') 
       + QUOTENAME(Guarantor_Id) + ' as Guarantor' + cast(ROW_NUMBER() OVER (Order By Guarantor_Id) as varchar(16))
--	   + CAST(Guarantor_Id AS VARCHAR(16))
FROM (select Distinct Guarantor_ID from TmX_Loan_Application_To_Guarantor_Mapping where Loan_Application_ID=(select Loan_Application_Id from tmx_loan_application where Loan_Application_Number=@LoanApplicationNumber) AND Loan_Application_ID IS NOT NULL) AS Questions

select  @ColumnNames += QUOTENAME(Guarantor_ID)+',' from TmX_Loan_Application_To_Guarantor_Mapping where Loan_Application_ID=(select Loan_Application_Id from tmx_loan_application where Loan_Application_Number=@LoanApplicationNumber) AND Loan_Application_ID IS NOT NULL 
IF (LEN(@ColumnNames)>0)
set @ColumnNames = LEFT(@ColumnNames,LEN(@ColumnNames)-1);
--print @ColumnNames


set @query='
select 
--convert(nvarchar(max),
--CASE when '+@culture+'=ar and Field_Name=''Loan_Status'' then N''??? ??? ?????'' else Field_Name 
--END)
--AS
Field_Name, '+@HeaderName+' from( 
select
convert (nvarchar(400),Case when tg.Guarantor_ID is NULL then ''0'' else tg.Guarantor_ID END) as Guarantor_Id, 
convert(nvarchar(400),(CASE when (select Visible_Value from TmX_Lookup where Lookup_ID=(select JSON_VALUE(tg.udf_data,''$.ExistingGuarantor''))) IS NULL then ''Empty'' else (select Visible_Value from TmX_Lookup where Lookup_ID=(select JSON_VALUE(tg.udf_data,''$.ExistingGuarantor''))) END)) AS Existing_Client,
convert(nvarchar(400),(CASE when (tp.Person_First_Name + '' '' + (select JSON_VALUE(tp.udf_data,''$.PersonFatherName'')) + '' '' + (select JSON_VALUE(tp.udf_data,''$.PersonGrandFatherName'')) +  tp.Person_Last_Name) IS NULL then ''Empty'' else (tp.Person_First_Name + '' '' + (select JSON_VALUE(tp.udf_data,''$.PersonFatherName'')) + '' '' + (select JSON_VALUE(tp.udf_data,''$.PersonGrandFatherName'')) +  tp.Person_Last_Name) END)) AS Full_Name,
convert(nvarchar(400),(CASE when (select JSON_VALUE(tg.udf_data,''$.LoanStatus'')) IS NULL then ''Empty'' else (select JSON_VALUE(tg.udf_data,''$.LoanStatus'')) END)) AS Loan_Status,
convert(nvarchar(400),(CASE when (select JSON_VALUE(tg.udf_data,''$.LastLoanAmount'')) IS NULL then ''0'' else (select JSON_VALUE(tg.udf_data,''$.LastLoanAmount'')) END)) AS Last_Loan_Amount,
convert(nvarchar(400),(CASE when (select JSON_VALUE(tg.udf_data,''$.OldOutstandingBalance'')) IS NULL then ''0'' else (select JSON_VALUE(tg.udf_data,''$.OldOutstandingBalance'')) END)) AS Last_Loan_Outstanding_Amount,
convert(nvarchar(400),(CASE when (select JSON_VALUE(tg.udf_data,''$.LatePaymentCount'')) IS NULL then ''0'' else (select JSON_VALUE(tg.udf_data,''$.LatePaymentCount'')) END)) AS Number_Of_Late_Payments,
convert(nvarchar(400),(CASE when (select JSON_VALUE(tp.udf_data,''$.PersonAge'')) IS NULL then ''0'' else (select JSON_VALUE(tp.udf_data,''$.PersonAge'')) END)) AS Age,
convert(nvarchar(400),(CASE when (select Visible_Value from TmX_Lookup where Lookup_ID=tp.Person_Marital_Status_Lkp and Lookup_Id is not null) IS null then ''Empty'' else (select Visible_Value from TmX_Lookup where Lookup_ID=tp.Person_Marital_Status_Lkp and Lookup_Id is not null) END )) AS Marital_Status,
convert(nvarchar(400),(CASE when (select JSON_VALUE(tp.udf_data,''$.PersonSpouseName'')) IS NULL then ''Empty'' else (select JSON_VALUE(tp.udf_data,''$.PersonSpouseName'')) END)) AS Spouse_Name,
convert(nvarchar(400),(CASE when tp.Family_Members_Count is NULL then ''0'' else tp.Family_Members_Count END)) AS Number_Of_Dependents,
convert(nvarchar(400),(CASE when ta.Address_Line_1 IS NULL Then ''Empty'' else ta.Address_Line_1 END)) AS Home_Address,
convert(nvarchar(400),(CASE when tppd.Office_Address IS NULL then ''Empty'' else tppd.Office_Address END)) AS Office_Address,
convert(nvarchar(400),(CASE when tppd.Years_of_Engagement IS NULL then ''0'' else tppd.Years_of_Engagement END)) AS Current_Job_Tenure_In_Years,
convert(nvarchar(400),(CASE when (select JSON_VALUE(tp.udf_data,''$.GuarantorMFIRelationToStaff'')) IS NULL then ''Empty'' else (select JSON_VALUE(tp.udf_data,''$.GuarantorMFIRelationToStaff'')) END)) as Related_Relatives_To_Vitas_Staff
from TmX_Loan_Application txla INNER Join TmX_Loan_Application_To_Guarantor_Mapping tlgm on txla.Loan_Application_ID=tlgm.Loan_Application_ID
							   Inner Join TmX_Guarantor tg on tlgm.Guarantor_ID=tg. Guarantor_ID
							   INNER JOIN TmX_Person tp on tg.Person_ID=tp.Person_ID
							   INNER JOIN TmX_Person_Profession_Detail tppd on tp.Person_ID= tppd.Person_ID
							   INNER JOIN TmX_Person_To_Address_Mapping tpam on tp.Person_ID=tpam.Person_ID
							   INNER JOIN TmX_Address ta on tpam.Address_ID=ta.Address_ID
where txla.Loan_Application_Number = '''+@LoanApplicationNumber+''' ) as src
unpivot (
value for Field_Name in (Existing_Client,Full_Name,Loan_Status,Last_Loan_Amount,Last_Loan_Outstanding_Amount,Number_Of_Late_Payments,Age,Marital_Status,Spouse_Name,Number_Of_Dependents,Home_Address,Office_Address,Current_Job_Tenure_In_Years,Related_Relatives_To_Vitas_Staff)
) piv
pivot(
max([value])
for Guarantor_Id in ('+@ColumnNames+')
) piv 
order by case (Field_Name)
when ''Existing_Client'' then 1
when ''Full_Name'' then 2
when ''Loan_Status'' then 3
when ''Last_Loan_Amount'' then 4
when ''Last_Loan_Outstanding_Amount'' then 5
when ''Number_Of_Late_Payments'' then 6
when ''Age'' then 7
when ''Marital_Status'' then 8
when ''Spouse_Name'' then 9
when ''Number_Of_Dependents'' then 10
when ''Home_Address'' then 11
when ''Office_Address'' then 12
when ''Current_Job_Tenure_In_Years'' then 13
when ''Related_Relatives_To_Vitas_Staff'' then 14
END
'
--print @query
IF (LEN(@ColumnNames)>0)
execute sp_executesql @query;
--print @query

RETURN 0

GO
/* === dbo.sp_helpdiagramdefinition (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_helpdiagramdefinition] @diagramname sysname , @owner_id int  = null   
 WITH 
 EXECUTE AS 'dbo'  
 AS BEGIN
		set nocount on

		declare @theId 		int
		declare @IsDbo 		int
		declare @DiagId		int
		declare @UIDFound	int
	
		if(@diagramname is null)
		begin
			RAISERROR (N'E_INVALIDARG', 16, 1);
			return -1
		end
	
		execute as caller;
		select @theId = DATABASE_PRINCIPAL_ID();
		select @IsDbo = IS_MEMBER(N'db_owner');
		if(@owner_id is null)
			select @owner_id = @theId;
		revert; 
	
		select @DiagId = diagram_id, @UIDFound = principal_id from dbo.sysdiagrams where principal_id = @owner_id and name = @diagramname;
		if(@DiagId IS NULL or (@IsDbo = 0 and @UIDFound <> @theId ))
		begin
			RAISERROR ('Diagram does not exist or you do not have permission.', 16, 1);
			return -3
		end

		select version, definition FROM dbo.sysdiagrams where diagram_id = @DiagId ; 
		return 0
	END

GO
/* === dbo.sp_helpdiagrams (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_helpdiagrams] @diagramname sysname  = NULL , @owner_id int  = NULL   
 WITH 
 EXECUTE AS 'dbo'  
 AS BEGIN
		DECLARE @user sysname
		DECLARE @dboLogin bit
		EXECUTE AS CALLER;
			SET @user = USER_NAME();
			SET @dboLogin = CONVERT(bit,IS_MEMBER('db_owner'));
		REVERT;
		SELECT
			[Database] = DB_NAME(),
			[Name] = name,
			[ID] = diagram_id,
			[Owner] = USER_NAME(principal_id),
			[OwnerID] = principal_id
		FROM
			sysdiagrams
		WHERE
			(@dboLogin = 1 OR USER_NAME(principal_id) = @user) AND
			(@diagramname IS NULL OR name = @diagramname) AND
			(@owner_id IS NULL OR principal_id = @owner_id)
		ORDER BY
			4, 5, 1
	END

GO
/* === dbo.sp_hs_code_details_report (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_hs_code_details_report]

AS
select * from HSCode_Details_Lkp_v 
	
Return 0
	--where cm.Customer_Code =@CUSTOMER_ID;
	
Return 0;
GO
/* === dbo.sp_kyc_report (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_kyc_report]
	--@CUSTOMER_ID 	nvarchar
AS
select
		cm.customer_code 'Customer_ID',
		ISNULL(json_value(a.UDF_Data,'$.FullLglNm'),'') AS 'Full_Legal_Name',
		ISNULL(json_value(a.UDF_Data,'$.FullLglAdd'),'') AS 'Full_Legal_Address',
		ISNULL(json_value(a.UDF_Data,'$.KycParam25'),'') AS 'Details_of_Share_Holding',
		ISNULL(json_value(a.UDF_Data,'$.KycParam48'),'') AS 'Ultimate_Benificial_Owner',
		json_value(a.UDF_Data,'$.KycParam49'),'' AS 'SBP Business Code',
		json_value(a.UDF_Data,
		'$.PrmBusAdd') 'Primary Business Address',
		json_value(a.UDF_Data,
		'$.LineOfBus') 'Line of Business',
		json_value(a.UDF_Data,
		'$.KycParam23') 'Client On-Boarding Date',
		json_value(a.UDF_Data,
		'$.KycParam24') 'Date of Entity Incorporation',
		json_value(a.UDF_Data,
		'$.KycParam50') 'Stakes Of UBO',
		ISNULL(json_value(a.UDF_Data,'$.KycParam51'),'') AS 'Membership_No',
		ISNULL(json_value(a.UDF_Data,'$.KycParam52'),'') AS 'Membership_Expiry'	,
		--(select b.Visible_Value from TmX_Transaction_Detail td inner join TmX_Customer_Master txcm on txcm.Transaction_Id =td.Transaction_Id inner join TmX_Lookup b on json_value(td.UDF_Data,'$.KycParam1')=b.Lookup_ID where txcm.Customer_Code =@CUSTOMER_ID) 'PEP',
		--(select b.Visible_Value from TmX_Transaction_Detail td inner join TmX_Customer_Master txcm on txcm.Transaction_Id =td.Transaction_Id inner join TmX_Lookup b on json_value(td.UDF_Data,'$.KycParam26')=b.Lookup_ID where txcm.Customer_Code =@CUSTOMER_ID) 'Industry of Customer',
		--(select b.Visible_Value from TmX_Transaction_Detail td inner join TmX_Customer_Master txcm on txcm.Transaction_Id =td.Transaction_Id inner join TmX_Lookup b on json_value(td.UDF_Data,'$.KycParam27')=b.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Industry Sector',
		--(select b.Visible_Value from TmX_Transaction_Detail td inner join TmX_Customer_Master txcm on txcm.Transaction_Id =td.Transaction_Id inner join TmX_Lookup b on json_value(td.UDF_Data,'$.KycParam28')=b.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Legal Structure Of Business',
		json_value(a.UDF_Data,
		'$.KycParam3') 'Annual Turnover Debit',
		json_value(a.UDF_Data,
		'$.KycParam4') 'Person Authorized to Sign',
		json_value(a.UDF_Data,
		'$.KycParam54') 'Relationship with Customer',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPSC[0]'),'$.KycParam2')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPSC[1]'),'$.KycParam2')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPSC[2]'),'$.KycParam2')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPSC[3]'),'$.KycParam2')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPSC[4]'),'$.KycParam2')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Regional Offices Geographics',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPOR[0]'),'$.KycParam29')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPOR[1]'),'$.KycParam29')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPOR[2]'),'$.KycParam29')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPOR[3]'),'$.KycParam29')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCSPOR[4]'),'$.KycParam29')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Shareholder Place',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTPFAC[0]'),'$.KycParam5')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTPFAC[1]'),'$.KycParam5')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTPFAC[2]'),'$.KycParam5')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTPFAC[3]'),'$.KycParam5')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTPFAC[4]'),'$.KycParam5')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Trade Product Facility',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCDCITC[0]'),'$.KycParam76')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCDCITC[1]'),'$.KycParam76')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCDCITC[2]'),'$.KycParam76')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCDCITC[3]'),'$.KycParam76')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCDCITC[4]'),'$.KycParam76')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Cross Border',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTOP[0]'),'$.KycParam31')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTOP[1]'),'$.KycParam31')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTOP[2]'),'$.KycParam31')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTOP[3]'),'$.KycParam31')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCTOP[4]'),'$.KycParam31')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Terms Of Payment',
		json_value(a.UDF_Data,
		'$.KycParam85') 'Counterparty CrossBorder',
		json_value(a.UDF_Data,
		'$.KycParam55') 'Trade Counterparty Local',
		json_value(a.UDF_Data,
		'$.KycParam56') 'Trade Counterparty',
		--(select b.Visible_Value from TmX_Transaction_Detail td inner join TmX_Customer_Master txcm on txcm.Transaction_Id =td.Transaction_Id inner join TmX_Lookup b on json_value(td.UDF_Data,'$.KycParam34')=b.Lookup_ID where txcm.Customer_Code =@CUSTOMER_ID) 'Related Party Geo',
		json_value(a.UDF_Data,
		'$.KycParam57') 'Other Party',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCLCPG[0]'),'$.KycParam6')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCLCPG[1]'),'$.KycParam6')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCLCPG[2]'),'$.KycParam6')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCLCPG[3]'),'$.KycParam6')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCLCPG[4]'),'$.KycParam6')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Local Counterparty Geo',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCFCPG[0]'),'$.KycParam7')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCFCPG[1]'),'$.KycParam7')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCFCPG[2]'),'$.KycParam7')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCFCPG[3]'),'$.KycParam7')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCFCPG[4]'),'$.KycParam7')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Foreign Counterparty Geo',
		json_value(a.UDF_Data,
		'$.KycParam59') 'Relevant HSCode',
		json_value(a.UDF_Data,
		'$.KycParam60') 'UOM',
		json_value(a.UDF_Data,
		'$.KycParam61') 'Average Pricing Goods',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCUTBU[0]'),'$.KycParam35')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCUTBU[1]'),'$.KycParam35')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCUTBU[2]'),'$.KycParam35')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCUTBU[3]'),'$.KycParam35')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCUTBU[4]'),'$.KycParam35')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Common UOMs',
		json_value(a.UDF_Data,
		'$.KycParam62') 'Shipment Size Import',
		json_value(a.UDF_Data,
		'$.KycParam63') 'Shipment Size Export',
		--(select b.Visible_Value from TmX_Transaction_Detail td inner join TmX_Customer_Master txcm on txcm.Transaction_Id =td.Transaction_Id inner join TmX_Lookup b on json_value(td.UDF_Data,'$.KycParam10')=b.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Defense Sector',
		json_value(a.UDF_Data,
		'$.KycParam75') 'Defense Goods Details',
		json_value(a.UDF_Data,
		'$.KycParam65') 'Purpose of Goods',
		json_value(a.UDF_Data,
		'$.KycParam66') 'EndUse of Goods',
		json_value(a.UDF_Data,
		'$.KycParam68') 'Attach Consent/License',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCOMG[0]'),'$.KycParam9')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCOMG[1]'),'$.KycParam9')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCOMG[2]'),'$.KycParam9')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCOMG[3]'),'$.KycParam9')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCCOMG[4]'),'$.KycParam9')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Country of Manufacture',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxHsCodeList[0]'),'$.KycParam8')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxHsCodeList[1]'),'$.KycParam8')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxHsCodeList[2]'),'$.KycParam8')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxHsCodeList[3]'),'$.KycParam8')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxHsCodeList[4]'),'$.KycParam8')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Goods Deatils',
		ISNULL(json_value(a.UDF_Data,
		'$.KycParam8'),'') AS  'Goods_Description',
		json_value(a.UDF_Data,
		'$.KycParam11') 'Port Of Loading Name',
		json_value(a.UDF_Data,
		'$.KycParam69') 'Port Of Discharge Name',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPL[0]'),'$.KycParam38')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPL[1]'),'$.KycParam38')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPL[2]'),'$.KycParam38')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPL[3]'),'$.KycParam38')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPL[4]'),'$.KycParam38')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Port of Loading Country',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPD[0]'),'$.KycParam39')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPD[1]'),'$.KycParam39')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPD[2]'),'$.KycParam39')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPD[3]'),'$.KycParam39')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCIPD[4]'),'$.KycParam39')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Port of Discharge Country',
		--(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCMOS[0]'),'$.KycParam12')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCMOS[1]'),'$.KycParam12')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCMOS[2]'),'$.KycParam12')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCMOS[3]'),'$.KycParam12')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCMOS[4]'),'$.KycParam12')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Mode of Shipment',
		 --(select concat(b.Visible_Value,',',b1.Visible_Value,',',b2.Visible_Value,',',b3.Visible_Value,',',b4.Visible_Value) from TmX_Customer_Master txcm inner join TmX_Lookup b on json_value(json_query(txcm.UDF_Data,'$.TmxKYCITUC[0]'),'$.KycParam41')=b.Lookup_ID left outer join TmX_Lookup b1 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCITUC[1]'),'$.KycParam41')=b1.Lookup_ID left outer join TmX_Lookup b2 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCITUC[2]'),'$.KycParam41')=b2.Lookup_ID left outer join TmX_Lookup b3 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCITUC[3]'),'$.KycParam41')=b3.Lookup_ID left outer join TmX_Lookup b4 on json_value(json_query(txcm.UDF_Data,'$.TmxKYCITUC[4]'),'$.KycParam41')=b4.Lookup_ID where txcm.Customer_Code=@CUSTOMER_ID) 'Incoterms',
		json_value(a.UDF_Data,
		'$.KycParam13') 'Overdue Export Bills',
		json_value(a.UDF_Data,
		'$.KycParam14') 'Outstanding Export Advance Payment',
		json_value(a.UDF_Data,
		'$.KycParam15') 'Outstanding Import Advance Payment',
		json_value(a.UDF_Data,
		'$.KycParam16') 'No of Strs Reported',
		json_value(a.UDF_Data,
		'$.KycParam17') 'No of Dishonored Payments',
		json_value(a.UDF_Data,
		'$.KycParam18') 'No of Outstanding Shipping Guarantees',
		json_value(a.UDF_Data,
		'$.KycParam19') 'Disbarment/Penalties',
		json_value(a.UDF_Data,
		'$.KycParam20') 'Performance of Personal Account',
		json_value(a.UDF_Data,
		'$.KycParam21') 'Overdue Export Bills',
		json_value(a.UDF_Data,
		'$.KycParam22') 'Overdue Import Bills',
		ISNULL(json_value(a.UDF_Data,
		'$.KycParam77'),'') AS 'Trade_Transactions_Till_Date',
		ISNULL(json_value(a.UDF_Data,
		'$.KycParam70'),'') AS 'Trade_Red_Flags_Raised'
 	from
		TmX_Transaction_Detail a
	inner join TmX_Customer_Master cm on
		a.Transaction_Id = cm.Transaction_Id 
		Order By 1 DESC
	--where cm.Customer_Code =@CUSTOMER_ID;
	
Return 0
	--where cm.Customer_Code =@CUSTOMER_ID;
	
Return 0

GO
/* === dbo.sp_loan_report (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_loan_report]
	@LoanApplicationId	int
AS
	SELECT Company_Branch_Id,Loan_Product_id,Loan_Application_Id,Client_Reference_Number,Loan_Application_Date,
	Requested_Loan_Amount,Approved_Loan_Amount,Total_Recieiveable_Amount,Loan_Disbursement_Date,Loan_Maturity_Date,Total_Installments,Installment_Amount
	from TmX_Loan_Application where Loan_Application_ID= @LoanApplicationId

RETURN 0

GO
/* === dbo.sp_loan_status_report (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE sp_loan_status_report
	@application_no nvarchar(50),
    @from_date  varchar(50),
    @branch_id  int,
    @to_date  varchar(50)
AS
BEGIN
	select distinct top 10 la.Loan_Application_Number,la.Status, la.Created_Date, cb.Branch_Name as Branch
	FROM dbo.Tmx_Loan_Application la
	 inner join dbo.Tmx_Company_Branch cb on la.company_branch_id = cb.company_branch_id
	 where
	  (isnull(@application_no,'0') = '0' or loan_application_number like concat('%',@application_no,'%')) and (isnull(@branch_id,0) = 0 or la.company_branch_id = @branch_id) and (@from_date is null or la.created_date BETWEEN @from_date AND isnull(@to_date, getdate()))
END

GO
/* === dbo.sp_location_hierarchy (SQL_STORED_PROCEDURE) === */
CREATE Proc [dbo].[sp_location_hierarchy]
@locationId int
as
Begin
WITH Locations AS 
        (
        SELECT  L1.Location_ID,L1.Location_Name,L1.Location_Code,L1.Location_Type_Lkp_ID,L1.Tenant_ID,L1.Parent_Location_ID, L1.Active_Flag ,L1.Created_Date
        FROM    TmX_Location L1
        WHERE   Location_ID = @locationId
        UNION ALL
        SELECT  L1.Location_ID,L1.Location_Name,L1.Location_Code,L1.Location_Type_Lkp_ID,L1.Tenant_ID,L1.Parent_Location_ID,L1.Active_Flag,L1.Created_Date
        FROM    TmX_Location L1 INNER JOIN
                Locations L2 ON L1.Parent_Location_ID = L2.Location_ID
        )
SELECT   
Location_ID as 'LocationId',
Location_Name as 'LocationName',
Location_Code as 'LocationCode' , 
Parent_Location_ID as 'ParentLocationId',
Location_Type_Lkp_ID as 'LocationTypeLkpId',
Active_Flag AS 'ActiveFlag'
FROM    Locations
order by Location_Name
RETURN
END

GO
/* === dbo.sp_operation_report (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_operation_report]  
 @LoanApplicationNumber varchar(100),  
 @BranchId int,  
 @NationalId nvarchar(100),  
 @offset int,  
 @FromDate datetime,  
 @ToDate datetime  
AS  
SELECT
CASE when txla.Loan_Application_Number IS NULL then '0' else txla.Loan_Application_Number END AS Loan_Application_Number,  
CASE when (tp.Person_First_Name + ' ' +tp.Person_Last_Name) IS NULL then 'Empty' else (tp.Person_First_Name + ' ' +tp.Person_Last_Name) END as client_name,  
  
CASE when txla.Requested_Loan_Amount IS NULL then 0 else txla.Requested_Loan_Amount END as Requested_Loan_Amount,  
CASE when br.Branch_Name IS NULL Then 'Empty' else br.Branch_Name END as Branch_Name,  
CASE when (txu.First_Name+ ' ' +txu.Last_Name) IS NULL then 'Empty' else (txu.First_Name+ ' ' +txu.Last_Name) END  as User_Name,  
(  dbo.GetRoleFromState(wpth.FromActivityName) )As From_State,  
(	dbo.GetRoleFromState(wpth.ToActivityName))As To_State,  

(Case (wpth.FromActivityName)     when 'Draft'  then DATEADD(minute,@offset,txla.Created_Date)  
 else DATEADD(minute,@offset,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime)) END) as statestartdate,  
 DATEADD(minute,@offset,wpth.transitiontime) as transitiontime,  
( Case (wpth.FromActivityName)    
 when 'Draft' then cast(DATEDIFF(second, txla.Created_Date,wpth.TransitionTime) / 86400 as varchar(4)) + ':' + CONVERT(CHAR(8),DATEADD(SECOND,DATEDIFF(SECOND,txla.Created_Date,wpth.TransitionTime) % 86400,0),108)  
 else cast(DATEDIFF(second,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime),wpth.TransitionTime)/ 86400 as varchar(4)) + ':' + CONVERT(CHAR(8),DATEADD(SECOND,DATEDIFF(second,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime),wpth.TransitionTime) % 86400,0),108)  
 END) AS Turn_Around_Time,  
 (CASE   
 when wpth.transitionclassifier IS NULL then 'Empty'  
 when wpth.transitionclassifier='NotSpecified' then 'Deviation'   
 else wpth.transitionclassifier END ) as transitionclassifier  
   
 INTO #Temp
FROM   
dbo.TmX_Loan_Application txla  INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON txla.Process_Instance_Id = wpth.ProcessId  
          INNER JOIN dbo.TmX_User txu ON wpth.ExecutorIdentityId = txu.User_ID  
          Inner JOIN TmX_Company_Branch br On txla.Company_Branch_Id=br.Company_Branch_Id  
          Inner JOIN TmX_Customer_Master tcm on txla.Loan_Application_ID=tcm.Loan_Application_Id  
          Inner JOIN TmX_Customer_Detail tcd on tcm.Customer_Master_Id=tcd.Customer_Master_Id  
          Inner Join TmX_Person tp on tcd.Person_ID=tp.Person_ID  
          INNER JOIN TmX_Person_National_Identifier tpni on tp.Person_ID=tpni.Person_ID 
          --INNER JOIN TmX_Loan_Application_Recommendation tlar on txla.Loan_Application_Id=tlar.Loan_Application_Id  
          --INNER JOIN Tmx_Loan_Application_Remark tlr on tlr.Created_By=txu.User_Name and tlr.Loan_Application_ID=txla.Loan_Application_ID  
WHERE (@LoanApplicationNumber = '0' OR @LoanApplicationNumber IS NULL OR @LoanApplicationNumber ='' OR txla.Loan_Application_Number like '%'+ @LoanApplicationNumber + '%') AND (br.Company_Branch_Id=@BranchId OR @BranchId IS NULL OR @BranchId=0 ) AND  ((tpni.National_Identifier_Value=@NationalId and @NationalId!=0)OR @NationalId IS NULL OR @NationalId =0) AND ((txla.Created_Date between @FromDate and isnull(NullIf(@ToDate, ''),getdate()) OR @FromDate IS NULL OR @FromDate='')  ) 
order by txla.Loan_Application_Number,TransitionTime  

select distinct * from #Temp where Turn_Around_Time <> '0:00:00:00' order by Loan_Application_Number, TransitionTime

  
RETURN 0

GO
/* === dbo.sp_operation_report_consolidated (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_operation_report_consolidated]  
 @LoanApplicationNumber varchar(100),  
 @BranchId int,  
 @NationalId nvarchar(100),  
 @offset int,  
 @FromDate datetime,  
 @ToDate datetime  
AS 
SELECT  
CASE when txla.Loan_Application_Number IS NULL then '0' else txla.Loan_Application_Number END AS Loan_Application_Number,  
CASE when (tp.Person_First_Name + ' ' +tp.Person_Last_Name) IS NULL then 'Empty' else (tp.Person_First_Name + ' ' +tp.Person_Last_Name) END as client_name,  
  
CASE when txla.Requested_Loan_Amount IS NULL then 0 else txla.Requested_Loan_Amount END as Requested_Loan_Amount,  
CASE when br.Branch_Name IS NULL Then 'Empty' else br.Branch_Name END as Branch_Name,  
CASE when (txu.First_Name+ ' ' +txu.Last_Name) IS NULL then 'Empty' else (txu.First_Name+ ' ' +txu.Last_Name) END  as User_Name,  
(  dbo.GetRoleFromState(wpth.FromActivityName) )As From_State,  
(	dbo.GetRoleFromState(wpth.ToActivityName))As To_State,  
(Case (wpth.FromActivityName)     when 'Draft'  then DATEADD(minute,@offset,txla.Created_Date)  
 else DATEADD(minute,@offset,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime)) END) as statestartdate,  
 DATEADD(minute,@offset,wpth.transitiontime) as transitiontime,  
( Case (wpth.FromActivityName)    
 when 'Draft' then cast(DATEDIFF(second, txla.Created_Date,wpth.TransitionTime) / 86400 as varchar(4)) + ':' + CONVERT(CHAR(8),DATEADD(SECOND,DATEDIFF(SECOND,txla.Created_Date,wpth.TransitionTime) % 86400,0),108)  
 else cast(DATEDIFF(second,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime),wpth.TransitionTime)/ 86400 as varchar(4)) + ':' + CONVERT(CHAR(8),DATEADD(SECOND,DATEDIFF(second,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime),wpth.TransitionTime) % 86400,0),108)  

 END) AS Turn_Around_Time,  

 (CASE   

 when wpth.transitionclassifier IS NULL then 'Empty'  

 when wpth.transitionclassifier='NotSpecified' then 'Deviation'   

 else wpth.transitionclassifier END ) as transitionclassifier  



 INTO #Temp

FROM   

dbo.TmX_Loan_Application txla  INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON txla.Process_Instance_Id = wpth.ProcessId  

          INNER JOIN dbo.TmX_User txu ON wpth.ExecutorIdentityId = txu.User_ID  

          Inner JOIN TmX_Company_Branch br On txla.Company_Branch_Id=br.Company_Branch_Id  

          Inner JOIN TmX_Customer_Master tcm on txla.Loan_Application_ID=tcm.Loan_Application_Id  

          Inner JOIN TmX_Customer_Detail tcd on tcm.Customer_Master_Id=tcd.Customer_Master_Id  

          Inner Join TmX_Person tp on tcd.Person_ID=tp.Person_ID  

          INNER JOIN TmX_Person_National_Identifier tpni on tp.Person_ID=tpni.Person_ID 

          --INNER JOIN TmX_Loan_Application_Recommendation tlar on txla.Loan_Application_Id=tlar.Loan_Application_Id  

          --INNER JOIN Tmx_Loan_Application_Remark tlr on tlr.Created_By=txu.User_Name and tlr.Loan_Application_ID=txla.Loan_Application_ID  

WHERE txla.Loan_Application_Number = CASE WHEN @LoanApplicationNumber > 0 THEN @LoanApplicationNumber ELSE txla.Loan_Application_Number END
AND br.Company_Branch_Id = CASE WHEN @BranchId > 0 THEN @BranchId ELSE br.Company_Branch_Id END
AND tpni.National_Identifier_Value = CASE WHEN @NationalId > 0 THEN @NationalId ELSE tpni.National_Identifier_Value END
AND (txla.Created_Date between @FromDate and @ToDate)   
order by txla.Loan_Application_Number,TransitionTime   

-- SELECT From_State, SUM(Turn_Around_Time) FROM #Temp t GROUP BY From_State

SELECT DISTINCT * INTO #Temp2 FROM #Temp

SELECT Loan_Application_Number, client_name, Requested_Loan_Amount, Branch_Name, User_Name, From_State, To_State, SUM(SUBSTRING(Turn_Around_Time, 1, CHARINDEX(':', Turn_Around_Time)-1) * 86400 +
DATEPART(HOUR, SUBSTRING(Turn_Around_Time, CHARINDEX(':', Turn_Around_Time)+1, LEN(Turn_Around_Time)-CHARINDEX(':', Turn_Around_Time)+1)) * 3600 +
DATEPART(MINUTE, SUBSTRING(Turn_Around_Time, CHARINDEX(':', Turn_Around_Time)+1, LEN(Turn_Around_Time)-CHARINDEX(':', Turn_Around_Time)+1)) * 60 +
DATEPART(SECOND, SUBSTRING(Turn_Around_Time, CHARINDEX(':', Turn_Around_Time)+1, LEN(Turn_Around_Time)-CHARINDEX(':', Turn_Around_Time)+1))) AS timeaggregate,
transitionclassifier
INTO #Temp3
FROM #Temp2
GROUP BY Loan_Application_Number, client_name, Requested_Loan_Amount, Branch_Name, User_Name, From_State, To_State, transitionclassifier

SELECT 
Loan_Application_Number, client_name, Requested_Loan_Amount, Branch_Name, User_Name, From_State, (CASE WHEN From_State = To_State THEN 'Assign To Me' else To_State END) AS To_State, '' AS statestartdate, '' AS transitiontime, cast(timeaggregate / 86400 as varchar(4)) + ':' + CONVERT(CHAR(8),DATEADD(SECOND,timeaggregate % 86400,0),108) AS Turn_Around_Time, transitionclassifier
FROM #Temp3
WHERE timeaggregate > 0;

GO
/* === dbo.sp_renamediagram (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_renamediagram] @diagramname sysname , @owner_id int  = null , @new_diagramname sysname   
 WITH 
 EXECUTE AS 'dbo'  
 AS BEGIN
		set nocount on
		declare @theId 			int
		declare @IsDbo 			int
		
		declare @UIDFound 		int
		declare @DiagId			int
		declare @DiagIdTarg		int
		declare @u_name			sysname
		if((@diagramname is null) or (@new_diagramname is null))
		begin
			RAISERROR ('Invalid value', 16, 1);
			return -1
		end
	
		EXECUTE AS CALLER;
		select @theId = DATABASE_PRINCIPAL_ID();
		select @IsDbo = IS_MEMBER(N'db_owner'); 
		if(@owner_id is null)
			select @owner_id = @theId;
		REVERT;
	
		select @u_name = USER_NAME(@owner_id)
	
		select @DiagId = diagram_id, @UIDFound = principal_id from dbo.sysdiagrams where principal_id = @owner_id and name = @diagramname 
		if(@DiagId IS NULL or (@IsDbo = 0 and @UIDFound <> @theId))
		begin
			RAISERROR ('Diagram does not exist or you do not have permission.', 16, 1)
			return -3
		end
	
		-- if((@u_name is not null) and (@new_diagramname = @diagramname))	-- nothing will change
		--	return 0;
	
		if(@u_name is null)
			select @DiagIdTarg = diagram_id from dbo.sysdiagrams where principal_id = @theId and name = @new_diagramname
		else
			select @DiagIdTarg = diagram_id from dbo.sysdiagrams where principal_id = @owner_id and name = @new_diagramname
	
		if((@DiagIdTarg is not null) and  @DiagId <> @DiagIdTarg)
		begin
			RAISERROR ('The name is already used.', 16, 1);
			return -2
		end		
	
		if(@u_name is null)
			update dbo.sysdiagrams set [name] = @new_diagramname, principal_id = @theId where diagram_id = @DiagId
		else
			update dbo.sysdiagrams set [name] = @new_diagramname where diagram_id = @DiagId
		return 0
	END

GO
/* === dbo.sp_session_history_report (SQL_STORED_PROCEDURE) === */
CREATE  PROCEDURE [dbo].[sp_session_history_report]  
@FromDate datetime,
@ToDate datetime,
@RoleId int = 0,
@UserId nvarchar(100) = NULL
AS

SELECT * INTO #Temp FROM (
SELECT
rle.role_name as ROLE_NAME,
US.user_name as USER_NAME,
sesn.LOGIN_DATE as LOGIN_DATE,
CASE when sesn.LOGOUT_DATE IS NULL then 
(case when sesn.token_expiry_time< getdate() then sesn.token_expiry_time else null end)
else sesn.LOGOUT_DATE END as LOGOUT_DATE, 
sesn.Event AS EVENT_NAME
FROM tmx_session_history sesn
joiN TMX_USER US ON US.USER_ID = sesn.user_id
join tmx_user_role_mapping urm on urm.user_id = US.user_id
join tmx_role rle on rle.role_id = urm.role_id
where ((sesn.LOGIN_DATE BETWEEN @FromDate AND @ToDate)
and (rle.role_id = @RoleId)
and (us.user_id = @UserId))
)temp
SELECT t.ROLE_NAME,t.USER_NAME,t.LOGIN_DATE,t.LOGOUT_DATE,t.EVENT_NAME FROM #Temp t
group by t.LOGIN_DATE,t.LOGOUT_DATE,t.EVENT_NAME,t.Role_Name,t.USER_NAME

DROP TABLE #Temp

GO
/* === dbo.sp_tat_report (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE sp_tat_report
	@application_no nvarchar(50),
    @from_date  varchar(50),
    @branch_id  int,
    @to_date  varchar(50)
AS
BEGIN
	select distinct top 10 la.Loan_Application_Number, cb.Branch_Name as Branch, fo.user_name as Loan_Officer, wpi.StateName as State,
	isnull(Approved_Loan_Amount,0) as Loan_Amount, cast(la.created_date as date) as Request_Date, isnull(convert(varchar,cast(forec.Decision_Date as date)),'') as FO_Recommendation_Date,
	isnull(convert(varchar,cast(tlrec.Decision_Date as date)),'') as TL_Recommendation_Date,isnull(convert(varchar,cast(bmrec.Decision_Date as date)),'') as BM_Decision_Date,
	isnull(convert(varchar,cast(carec.Decision_Date as date)),'') as CA_Decision_Date,isnull(convert(varchar,cast(camrec.Decision_Date as date)),'') as CAM_Decision_Date,
	isnull(convert(varchar,cast(wpth2.TransitionTime as date)),'') as Finalise_Date, isnull(abs(DATEDIFF(day, la.created_date, bmrec.Decision_Date)),'0') as BM_TAT,
	isnull(abs(DATEDIFF(day, la.created_date, carec.Decision_Date)),'0') as CA_TAT, isnull(abs(DATEDIFF(day, la.created_date, camrec.Decision_Date)),'0') as CAM_TAT,
	isnull(abs(DATEDIFF(day, la.created_date, wpth2.TransitionTime)),'0') as MIS_TAT
	FROM dbo.Tmx_Loan_Application la
	 inner join dbo.Tmx_Company_Branch cb on la.company_branch_id = cb.company_branch_id
	 inner join dbo.tmx_user fo on fo.user_id = (select top 1 executoridentityid from dbo.workflowprocesstransitionhistory where processid = la.process_instance_id and fromactivityname = 'Draft' order by transitiontime)
	 inner join dbo.workflowprocessinstance wpi on wpi.id = la.process_instance_id
	 left join dbo.Tmx_Loan_Application_Recommendation forec on forec.loan_Application_id = la.loan_application_id and forec.role_lkp = 1
	 left join dbo.Tmx_Loan_Application_Recommendation tlrec on tlrec.loan_Application_id = la.loan_application_id and tlrec.role_lkp = 2
	 left join dbo.Tmx_Loan_Application_Recommendation bmrec on bmrec.loan_Application_id = la.loan_application_id and bmrec.role_lkp = 3
	 left join dbo.Tmx_Loan_Application_Recommendation carec on carec.loan_Application_id = la.loan_application_id and carec.role_lkp = 4
	 left outer join dbo.Tmx_Loan_Application_Recommendation camrec on camrec.loan_Application_id = la.loan_application_id and camrec.role_lkp = 5
	 left join dbo.workflowprocesstransitionhistory wpth2 on wpth2.processid = la.process_instance_id and wpth2.isFinalised=1
	 where
	  (isnull(@application_no,'0') = '0' or loan_application_number like concat('%',@application_no,'%')) and (isnull(@branch_id,0) = 0 or la.company_branch_id = @branch_id) and (@from_date is null or la.created_date BETWEEN @from_date AND isnull(@to_date, getdate()))
END

GO
/* === dbo.sp_tat_summary_report (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [dbo].[sp_tat_summary_report]   
    
 @ApplicationDate datetime = NULL,      
 @BranchId int = NULL,      
 @EndState varchar(100) =NULL,    
 @LoanApplicationNumber varchar(100) = NULL,     
 @StartState varchar(100)= NULL,    
 @offset int  = 0    
     
AS     
SELECT      
CASE when txla.Loan_Application_Number IS NULL then '0' else txla.Loan_Application_Number END AS Loan_Application_Number,  
CASE WHEN txla.Approved_Loan_Amount IS NULL THEN 0 ELSE txla.Approved_Loan_Amount END AS Approved_Loan_Amount,  
txla.Loan_Application_Date,    
--(  dbo.GetRoleFromState(wpth.FromActivityName) )    
wpth.FromStateName As From_State,      
--( dbo.GetRoleFromState(wpth.ToActivityName))As    
wpth.ToStateName AS To_State,      
(Case (wpth.FromActivityName)     when 'Draft'  then DATEADD(minute,@offset,txla.Created_Date)      
 else DATEADD(minute,@offset,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime)) END) as statestartdate,      
 DATEADD(minute,@offset,wpth.transitiontime) as transitiontime,      
( Case (wpth.FromActivityName)        
 when 'Draft' then cast(DATEDIFF(second, txla.Created_Date,wpth.TransitionTime) / 86400 as varchar(4)) + ':' + CONVERT(CHAR(8),DATEADD(SECOND,DATEDIFF(SECOND,txla.Created_Date,wpth.TransitionTime) % 86400,0),108)      
 else cast(DATEDIFF(second,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime),wpth.TransitionTime)/ 86400 as varchar(4)) + ':' + CONVERT(CHAR(8),DATEADD(SECOND,DATEDIFF(second,lag(wpth.TransitionTime,1) OVER(ORDER BY [TransitionTime],wpth.TransitionTime),wpth.TransitionTime) % 86400,0),108)      
    
 END) AS Turn_Around_Time    
    
 INTO #Temp    
    
FROM       
    
dbo.TmX_Loan_Application txla  INNER JOIN dbo.WorkflowProcessTransitionHistory wpth ON txla.Process_Instance_Id = wpth.ProcessId      
    
          INNER JOIN dbo.TmX_User txu ON wpth.ExecutorIdentityId = txu.User_ID      
    
          Inner JOIN TmX_Company_Branch br On txla.Company_Branch_Id=br.Company_Branch_Id      
    
WHERE (txla.Loan_Application_Number = @LoanApplicationNumber or @LoanApplicationNumber is null or @LoanApplicationNumber = '')    
AND (br.Company_Branch_Id = @BranchId or isnull(@BranchId,0) = 0)    
and (txla.Loan_Application_Date between DATEADD(minute,@offset,@ApplicationDate) and DATEADD(day, 1, DATEADD(minute,@offset,@ApplicationDate)) or @ApplicationDate is null or @ApplicationDate = '')    
--and (wpth.FromStateName = @StartState or @StartState is null or @StartState = '')    
--and (wpth.ToStateName = @EndState or @EndState is null or @EndState = '')    
order by txla.Loan_Application_Number,txla.Loan_Application_Date ,wpth.TransitionTime      
    
-- SELECT From_State, SUM(Turn_Around_Time) FROM #Temp t GROUP BY From_State    
    
SELECT DISTINCT * INTO #Temp2 FROM #Temp    
    
SELECT Loan_Application_Number,Approved_Loan_Amount,Loan_Application_Date, From_State, To_State, min(statestartdate) as statestartdate, max(transitiontime) as transitiontime, SUM(SUBSTRING(Turn_Around_Time, 1, CHARINDEX(':', Turn_Around_Time)-1) * 86400 +
    
DATEPART(HOUR, SUBSTRING(Turn_Around_Time, CHARINDEX(':', Turn_Around_Time)+1, LEN(Turn_Around_Time)-CHARINDEX(':', Turn_Around_Time)+1)) * 3600 +    
DATEPART(MINUTE, SUBSTRING(Turn_Around_Time, CHARINDEX(':', Turn_Around_Time)+1, LEN(Turn_Around_Time)-CHARINDEX(':', Turn_Around_Time)+1)) * 60 +    
DATEPART(SECOND, SUBSTRING(Turn_Around_Time, CHARINDEX(':', Turn_Around_Time)+1, LEN(Turn_Around_Time)-CHARINDEX(':', Turn_Around_Time)+1))) AS timeaggregate    
INTO #Temp3    
FROM #Temp2    
GROUP BY Loan_Application_Number,Approved_Loan_Amount,Loan_Application_Date, From_State, To_State    
    
SELECT     
 Loan_Application_Number  
,Approved_Loan_Amount,Loan_Application_Date, From_State, (CASE WHEN From_State = To_State THEN 'Assign To Me' else To_State END) AS To_State, statestartdate, transitiontime, cast(timeaggregate / 86400 as varchar(4)) + ':' + CONVERT(CHAR(8),DATEADD(SECOND,
timeaggregate % 86400,0),108) AS Turn_Around_Time    
FROM #Temp3 AS t1    
WHERE timeaggregate > 0 AND ( (ISNULL(@StartState, '') = '' AND ISNULL(@EndState,'') = '') OR   
(  
  
EXISTS (SELECT 1 FROM #Temp3 AS t2 WHERE t1.Loan_Application_Number =  t2.Loan_Application_Number   
AND t1.transitiontime >= (SELECT MIN(transitiontime) FROM #Temp3 t3 WHERE t3.From_State = @StartState AND t2.Loan_Application_Number = t3.Loan_Application_Number)  
AND t1.transitiontime <= (SELECT Max(transitiontime) FROM #Temp3 t3 WHERE t3.To_State = @EndState AND  t2.Loan_Application_Number = t3.Loan_Application_Number)  
)  
)   
)   ORDER BY statestartdate;

GO
/* === dbo.sp_tbml_report (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE dbo.sp_tbml_report
AS 
select
	a.Transaction_Date,
	a.Client_Reference_Number,
	a.Customer_Code,
	a.Customer_Name,
	a.Product_Name,
	a.Creator_Name,
	ISNULL(a.Inbox_Name,'') Inbox_Name,
	a.Status,
	case 
	when json_value(b.UDF_Data,'$.ILFCheckbox') = 1 then 'Import LC Issuance'
	when json_value(b.UDF_Data,'$.ICRCheckbox') = 1 then 'Import Contract Registration'
	when json_value(b.UDF_Data,'$.ICACheckbox') = 1 then 'Import Contract Amendment'
	when json_value(b.UDF_Data,'$.ILACheckbox') = 1 then 'Import LC Amendment'
	when json_value(b.UDF_Data,'$.SGCheckbox') = 1 then 'Shipping Guarantee'
	when json_value(b.UDF_Data,'$.IDCheckbox') = 1 then 'Import Drawing'
	when json_value(b.UDF_Data,'$.ICDCheckbox') = 1 then 'Import Contract Drawing'
	when json_value(b.UDF_Data,'$.IOACheckbox') = 1 then 'Import Open Account'
	when json_value(b.UDF_Data,'$.IAPPCheckbox') = 1 then 'Import Advance Payment Performance'
	when json_value(b.UDF_Data,'$.IAPCheckbox') = 1 then 'Import Advance Payment'
	when json_value(b.UDF_Data,'$.ELAFCheckboxE') = 1 then 'Export LC Advising'
	when json_value(b.UDF_Data,'$.ELALCheckboxF') = 1 then 'Export LC Document Lodgement'
	when json_value(b.UDF_Data,'$.ELAMFCheckboxG') = 1 then 'Export LC Amendment'
	when json_value(b.UDF_Data,'$.EOCCheckboxA') = 1 then 'Export Collections'
	when json_value(b.UDF_Data,'$.EAPCheckboxC') = 1 then 'Export Advance Payment'
	when json_value(b.UDF_Data,'$.EAPPCheckboxD') = 1 then 'Export Advance Payment Performance'
	else ''
	end 'Transaction_Type'
from
	TmX_Transaction_VW a inner join TmX_Transaction_Detail b on a.Transaction_ID =b.Transaction_Id 
where
	a.Product_Id in (2, 3) 
order by a.Transaction_Date desc;
Return 0
GO
/* === dbo.sp_upgraddiagrams (SQL_STORED_PROCEDURE) === */
CREATE PROCEDURE [dbo].[sp_upgraddiagrams]   
   
 AS BEGIN
		IF OBJECT_ID(N'dbo.sysdiagrams') IS NOT NULL
			return 0;
	
		CREATE TABLE dbo.sysdiagrams
		(
			name sysname NOT NULL,
			principal_id int NOT NULL,	-- we may change it to varbinary(85)
			diagram_id int PRIMARY KEY IDENTITY,
			version int,
	
			definition varbinary(max)
			CONSTRAINT UK_principal_name UNIQUE
			(
				principal_id,
				name
			)
		);


		/* Add this if we need to have some form of extended properties for diagrams */
		/*
		IF OBJECT_ID(N'dbo.sysdiagram_properties') IS NULL
		BEGIN
			CREATE TABLE dbo.sysdiagram_properties
			(
				diagram_id int,
				name sysname,
				value varbinary(max) NOT NULL
			)
		END
		*/

		IF OBJECT_ID(N'dbo.dtproperties') IS NOT NULL
		begin
			insert into dbo.sysdiagrams
			(
				[name],
				[principal_id],
				[version],
				[definition]
			)
			select	 
				convert(sysname, dgnm.[uvalue]),
				DATABASE_PRINCIPAL_ID(N'dbo'),			-- will change to the sid of sa
				0,							-- zero for old format, dgdef.[version],
				dgdef.[lvalue]
			from dbo.[dtproperties] dgnm
				inner join dbo.[dtproperties] dggd on dggd.[property] = 'DtgSchemaGUID' and dggd.[objectid] = dgnm.[objectid]	
				inner join dbo.[dtproperties] dgdef on dgdef.[property] = 'DtgSchemaDATA' and dgdef.[objectid] = dgnm.[objectid]
				
			where dgnm.[property] = 'DtgSchemaNAME' and dggd.[uvalue] like N'_EA3E6268-D998-11CE-9454-00AA00A3F36E_' 
			return 2;
		end
		return 1;
	END

GO
/* === dbo.Split_String (SQL_TABLE_VALUED_FUNCTION) === */
create FUNCTION [dbo].[Split_String](@String varchar(MAX), @Delimiter char(1))       
    returns @temptable TABLE (items varchar(MAX))       
    as       
    begin      
        declare @idx int       
        declare @slice varchar(8000)       

        select @idx = 1       
            if len(@String)<1 or @String is null  return       

        while @idx!= 0       
        begin       
            set @idx = charindex(@Delimiter,@String)       
            if @idx!=0       
                set @slice = left(@String,@idx - 1)       
            else       
                set @slice = @String       

            if(len(@slice)>0)  
                insert into @temptable(Items) values(@slice)       

            set @String = right(@String,len(@String) - @idx)       
            if len(@String) = 0 break       
        end   
    return 
    end;

GO
/* === dbo.StagingPROC (SQL_STORED_PROCEDURE) === */
CREATE PROC StagingPROC AS
BEGIN 
	TRUNCATE TABLE tmx_transaction_detail_stg;
	TRUNCATE TABLE Transaction_Detail_STG_POSTSCNRO;
INSERT INTO tmx_transaction_detail_stg SELECT * FROM tmx_transaction_detail;

-- Remove duplicate entries with reference to currNo and corresponding category
WITH lc
     AS (SELECT Row_number()
                  OVER (
                    partition BY Json_value(TD.udf_data, '$.CategoryCode'),
                  Json_value(TD.udf_data, '$.CurrNo'), T.client_reference_number
                    ORDER BY T.client_reference_number) AS DuplicateCount,
                Json_value(udf_data, '$.CategoryCode')  AS categoryCode,
                Json_value(udf_data, '$.CurrNo')        AS eventNumber,
                T.client_reference_number,
                T.transaction_id
         FROM   tmx_transaction_detail_stg TD,
                tmx_transaction T
         WHERE  TD.transaction_id = T.transaction_id)
DELETE tmx_transaction_detail_stg
FROM   tmx_transaction_detail_stg
       INNER JOIN lc
               ON lc.transaction_id = tmx_transaction_detail_stg.transaction_id
WHERE  lc.duplicatecount > 1;


-- Returns a staging common table expression with all parameters
-- structured from multivalued columns and inserts into final staging table:

WITH lc_staging
     AS (SELECT txt.Client_Reference_Number AS LCID,
     			txt.Transaction_Id,
     			CASE 
     				WHEN txcm.Customer_Code IS NOT NULL THEN txcm.Customer_Code 
     				ELSE 'NA'
     				END
     			AS CustomerID,
     			CASE 
     				WHEN txcm.Customer_Name IS NOT NULL THEN txcm.Customer_Name 
     				ELSE 'NA'
     				END
     			AS CustomerName,
                Json_value(txtds.udf_data, '$.CategoryCode') AS categoryCode,
                Json_value(txtds.udf_data, '$.CurrNo')       AS eventNumber,
                CASE
                    WHEN Json_value(txtds.udf_data, '$.COCode') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.COCode')
                    WHEN Json_value(txtds.udf_data, '$.COCode1') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.COCode1')
                    WHEN Json_value(txtds.udf_data, '$.COCode2') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.COCode2')
                    WHEN Json_value(txtds.udf_data, '$.COCode3') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.COCode3')
                    WHEN Json_value(txtds.udf_data, '$.COCode4') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.COCode4')
                    WHEN Json_value(txtds.udf_data, '$.COCode5') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.COCode5')
                    WHEN Json_value(txtds.udf_data, '$.COCode6') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.COCode6')
                    WHEN Json_value(txtds.udf_data, '$.COCode7') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.COCode7')
                    ELSE 'NA'
                  END
                AS Cocode,
                CASE
                    WHEN Json_value(txtds.udf_data, '$.HSCode') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.HSCode')
                    WHEN Json_value(txtds.udf_data, '$.HSCode1') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.HSCode1')
                    WHEN Json_value(txtds.udf_data, '$.HSCode2') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.HSCode2')
                    WHEN Json_value(txtds.udf_data, '$.HSCode3') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.HSCode3')
                    WHEN Json_value(txtds.udf_data, '$.HSCode4') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.HSCode4')
                    WHEN Json_value(txtds.udf_data, '$.HSCode5') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.HSCode5')
                    WHEN Json_value(txtds.udf_data, '$.HSCode6') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.HSCode6')
                    WHEN Json_value(txtds.udf_data, '$.FTHSCode') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.FTHSCode')
                    WHEN Json_value(txtds.udf_data, '$.FTHSCode01') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.FTHSCode01')
                    WHEN Json_value(txtds.udf_data, '$.FTHSCode02') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.FTHSCode02')
                    WHEN Json_value(txtds.udf_data, '$.FTHSCode03') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.FTHSCode03')
                    ELSE 'NA'
                  END
                AS HSCode,
                CASE
                    WHEN CAST(Json_value(txtds.udf_data, '$.LCAmount') as nvarchar(10)) NOT IN ('NULL','0') THEN Json_value(txtds.udf_data, '$.LCAmount') 
					WHEN CAST(Json_value(txtds.udf_data, '$.LCAmount1') as nvarchar(10)) NOT IN ('NULL','0') THEN Json_value(txtds.udf_data, '$.LCAmount1')
					WHEN CAST(Json_value(txtds.udf_data, '$.LCAmount2') as nvarchar(10)) NOT IN ('NULL','0') THEN Json_value(txtds.udf_data, '$.LCAmount2')
					WHEN CAST(Json_value(txtds.udf_data, '$.LCAmount3') as nvarchar(10)) NOT IN ('NULL','0') THEN Json_value(txtds.udf_data, '$.LCAmount3')
					WHEN CAST(Json_value(txtds.udf_data, '$.LCAmount4') as nvarchar(10)) NOT IN ('NULL','0') THEN Json_value(txtds.udf_data, '$.LCAmount4')
					WHEN CAST(Json_value(txtds.udf_data, '$.LCAmount5') as nvarchar(10)) NOT IN ('NULL','0')THEN Json_value(txtds.udf_data, '$.LCAmount5')
					WHEN CAST(Json_value(txtds.udf_data, '$.DocAmnt') as nvarchar(10)) NOT IN ('NULL','0') THEN Json_value(txtds.udf_data, '$.DocAmnt')
					WHEN CAST(Json_value(txtds.udf_data, '$.DebitAmount') as nvarchar(10)) NOT IN ('NULL','0') THEN Json_value(txtds.udf_data, '$.DebitAmount')
					ELSE '0'
                  END
                AS LCAmount,
                CASE
                    WHEN CAST(Json_value(txtds.udf_data, '$.Quantity') as nvarchar(10)) NOT IN ('NULL','0') THEN Json_value(txtds.udf_data, '$.Quantity')
                    ELSE '0'
                    END
                AS Quantity,
                CASE
                    WHEN Json_value(txtds.udf_data, '$.GoodsDescription') IS NOT NULL THEN  LEFT(Json_value(txtds.udf_data, '$.GoodsDescription'),500)
                    WHEN Json_value(txtds.udf_data, '$.GoodsDescription11') IS NOT NULL THEN  LEFT(Json_value(txtds.udf_data, '$.GoodsDescription11'),500)
                	ELSE 'No Description'
                END
                AS GoodsDescription,
                CASE
                    WHEN CAST(Json_value(txtds.udf_data, '$.SellUnitPrice') as nvarchar(10)) NOT IN ('NULL','0') THEN  Json_value(txtds.udf_data, '$.SellUnitPrice')
                	ELSE '0'
                END
                AS SellUnitPrice,
                CONVERT(varchar,txt.Created_Date,112) AS LCDate,
                CASE
                    WHEN Json_value(txtds.udf_data, '$.UNITCURRENCY') IS NOT NULL THEN  Json_value(txtds.udf_data, '$.UNITCURRENCY')
                	ELSE 'USD'
                END
                AS UnitCurrency,
                CASE
                    WHEN txtds.UDF_Data LIKE '%BILL OF LADING%' OR txtds.UDF_Data LIKE '%BILLS OF LADING%' THEN 'BILL OF LADING'
                	ELSE 'BILL OF EXCHANGE'
                END
                AS DocumentName,
                CONCAT(CONVERT(varchar,txt.Created_Date,8),'+05:00') AS LCTime
         FROM   tmx_transaction_detail_stg txtds, TmX_Transaction txt, TmX_Customer_Master txcm 
         WHERE  Json_value(txtds.udf_data, '$.CategoryCode') NOT IN (
                'IW', 'EW', 'LOG', 'SG' )
                AND txt.Transaction_Id = txtds.Transaction_Id
                AND txt.Transaction_Id = txcm.Transaction_Id 
        )
INSERT INTO Transaction_Detail_STG_POSTSCNRO SELECT Transaction_Id as '1 - Transaction_Id',
		lcid as '2 - LC ID',
       categorycode as '3 - Tab Category',
       CASE 
       		WHEN categorycode IN ('ILL','ILA','ILF','ICL','IAP','IAPP','ID','ICR','IOA') THEN 'ILC'
       		WHEN categorycode IN ('ELF','ELA','ELL','EOC','ED','EAP','EAPP') THEN 'ELC'
       		ELSE 'ILC'
       		END
       	 AS '4 - Oracle TFC Product Type',
       CASE 
       		WHEN categorycode IN ('ILL','ILF','ICL','ID','ICR','IOA','ELF','ELL','EOC','ED') THEN 'ISSU'
       		WHEN categorycode IN ('EAP','IAP') THEN 'REIM'
       		WHEN categorycode IN ('ELA','ILA') THEN 'AMND'
       		WHEN categorycode IN ('EAPP','IAPP') THEN 'CNCL'
       		ELSE 'ISSU'
       		END
       	AS '5 - LC Type',
       	DocumentName AS '6 - Document Name',
       	LCDate AS '7 - LC Date',
       	LCTime  AS '8 - LC Time',
       eventnumber  AS '9 - Event Number',
       CASE
       		WHEN DocumentName LIKE 'BILL OF LADING' THEN 'T'
       		WHEN DocumentName LIKE 'BILL OF EXCHANGE' THEN 'B'
       END
       AS '10 - Document Type',
       Cocode AS '11 - Branch Identifier',
       hscode AS '12 - HS Code',
       Quantity AS '13 - Quantity',
       UnitCurrency AS '14 - Unit Currency',
       GoodsDescription AS '15 - Goods Description',
       sellunitprice AS '16 - Unit Price',
       lcamount AS '17 - LC Amount',
       CustomerID AS '18 - Customer ID',
       CustomerName AS '19 - Customer Name'
FROM   lc_staging
ORDER BY lcid;
END;
GO
/* === dbo.string_agg (SQL_INLINE_TABLE_VALUED_FUNCTION) === */
CREATE FUNCTION string_agg (@value nvarchar(max), @separator nvarchar(5))
RETURNS TABLE WITH SCHEMABINDING AS RETURN
SELECT concatinatedTxt = 
  stuff((select @separator + @value for xml path('')), 1, 1, '');

GO
/* === dbo.tD_TmX_Loan_Product_Checklist (SQL_TRIGGER) === */




CREATE TRIGGER tD_TmX_Loan_Product_Checklist ON TmX_Loan_Product_Checklist FOR DELETE AS
/* ERwin Builtin Trigger */
/* DELETE trigger on TmX_Loan_Product_Checklist */
BEGIN
  DECLARE  @errno   int,
           @severity int,
           @state    int,
           @errmsg  varchar(255)
    /* ERwin Builtin Trigger */
    /* TmX_Tenant  TmX_Loan_Product_Checklist on child delete no action */
    /* ERWIN_RELATION:CHECKSUM="00031209", PARENT_OWNER="", PARENT_TABLE="TmX_Tenant"
    CHILD_OWNER="", CHILD_TABLE="TmX_Loan_Product_Checklist"
    P2C_VERB_PHRASE="", C2P_VERB_PHRASE="", 
    FK_CONSTRAINT="R_428", FK_COLUMNS="Tenant_ID" */
    IF EXISTS (SELECT * FROM deleted,TmX_Tenant
      WHERE
        /* %JoinFKPK(deleted,TmX_Tenant," = "," AND") */
        deleted.Tenant_ID = TmX_Tenant.Tenant_ID AND
        NOT EXISTS (
          SELECT * FROM TmX_Loan_Product_Checklist
          WHERE
            /* %JoinFKPK(TmX_Loan_Product_Checklist,TmX_Tenant," = "," AND") */
            TmX_Loan_Product_Checklist.Tenant_ID = TmX_Tenant.Tenant_ID
        )
    )
    BEGIN
      SELECT @errno  = 30010,
             @errmsg = 'Cannot delete last TmX_Loan_Product_Checklist because TmX_Tenant exists.'
      GOTO error
    END

    /* ERwin Builtin Trigger */
    /* TmX_Loan_Product  TmX_Loan_Product_Checklist on child delete no action */
    /* ERWIN_RELATION:CHECKSUM="00000000", PARENT_OWNER="", PARENT_TABLE="TmX_Loan_Product"
    CHILD_OWNER="", CHILD_TABLE="TmX_Loan_Product_Checklist"
    P2C_VERB_PHRASE="", C2P_VERB_PHRASE="", 
    FK_CONSTRAINT="R_427", FK_COLUMNS="Loan_Product_ID" */
    IF EXISTS (SELECT * FROM deleted,TmX_Loan_Product
      WHERE
        /* %JoinFKPK(deleted,TmX_Loan_Product," = "," AND") */
        deleted.Loan_Product_ID = TmX_Loan_Product.Loan_Product_ID AND
        NOT EXISTS (
          SELECT * FROM TmX_Loan_Product_Checklist
          WHERE
            /* %JoinFKPK(TmX_Loan_Product_Checklist,TmX_Loan_Product," = "," AND") */
            TmX_Loan_Product_Checklist.Loan_Product_ID = TmX_Loan_Product.Loan_Product_ID
        )
    )
    BEGIN
      SELECT @errno  = 30010,
             @errmsg = 'Cannot delete last TmX_Loan_Product_Checklist because TmX_Loan_Product exists.'
      GOTO error
    END


    /* ERwin Builtin Trigger */
    RETURN
error:
   RAISERROR (@errmsg, -- Message text.
              @severity, -- Severity (0~25).
              @state) -- State (0~255).
    rollback transaction
END

GO
/* === dbo.TmX_Account_Application_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_Account_Application_VW]
AS
WITH appCTE AS (SELECT        Process_Instance_ID, account_Application_ID, Company_Branch_Id, Account_Application_Number, Application_Status_Lkp, Creator_Id, Creator,Creator_Name, account_opening_request_date, Customer_Master_Id, 
                                                                 National_Identifier_Value, Status, Customer_Name, Product_Name, Product_Id, Branch_Code, User_Id, Product_Description, Total_Tenure, Branch_Name, Customer_Code, COUNT(*) AS Total_Rows, 
                                                                 Customer_Account_Number, Creator_Location_Id
                                       FROM            (SELECT        account.Process_Instance_Id AS Process_Instance_ID, account.Account_Application_ID AS account_Application_ID, account.Company_Branch_Id, account.Account_Application_Number, 
                                                                                           account.Application_Status_Lkp, account.User_Id AS Creator_Id, dbo.TmX_User.User_Name AS Creator,dbo.TmX_User.First_Name +' '+dbo.TmX_User.Last_Name AS Creator_Name,account.Account_Opening_Request_Date AS account_opening_request_date, 
                                                                                           dbo.TmX_Customer_Master.Customer_Master_Id, dbo.TmX_Customer_Master.National_Identifier_Value, dbo.TmX_Lookup.Visible_Value AS Status, dbo.TmX_Customer_Master.Customer_Name, 
                                                                                           dbo.TmX_Product.Product_Name, account.Product_Id, dbo.TmX_Company_Branch.Branch_Code, account.User_Id, dbo.TmX_Product.Product_Description, 
                                                                                           dbo.TmX_Product.Product_Tenure_Months AS Total_Tenure, dbo.TmX_Company_Branch.Branch_Name, dbo.TmX_Customer_Master.Customer_Code, 
                                                                                           account.Account_Number AS Customer_Account_Number, ISNULL(TmX_User.Location_ID,TmX_Company_Branch.Location_ID) AS Creator_Location_Id
                                                                 FROM            dbo.TmX_Account_Application AS account INNER JOIN
                                                                                           dbo.TmX_Product ON dbo.TmX_Product.Product_ID = account.Product_Id LEFT OUTER JOIN
                                                                                           dbo.TmX_User ON dbo.TmX_User.User_ID = account.User_Id INNER JOIN
                                                                                           dbo.TmX_Customer_Master ON dbo.TmX_Customer_Master.Account_Application_Id = account.Account_Application_ID INNER JOIN
                                                                                           dbo.TmX_Lookup ON dbo.TmX_Lookup.Lookup_ID = account.Application_Status_Lkp AND dbo.TmX_Lookup.Lookup_Type = 'APPLICATION_STATUS' INNER JOIN
                                                                                           dbo.TmX_Company_Branch ON dbo.TmX_Company_Branch.Company_Branch_Id = account.Company_Branch_Id LEFT OUTER JOIN
                                                                                           dbo.WorkflowProcessInstance AS wfInstnace ON account.Process_Instance_Id = wfInstnace.RootProcessId LEFT OUTER JOIN
                                                                                           dbo.WorkflowInbox AS wfInbox ON account.Process_Instance_Id = wfInbox.ProcessId LEFT OUTER JOIN
                                                                                           dbo.TmX_User AS inboxUsr ON wfInbox.IdentityId = inboxUsr.User_ID) AS accountApplication
                                       GROUP BY Process_Instance_ID, account_Application_ID, Company_Branch_Id, Account_Application_Number, Application_Status_Lkp, Creator_Id, Creator,Creator_Name, account_opening_request_date, Customer_Master_Id, 
                                                                 National_Identifier_Value, Status, Customer_Name, Product_Name, Product_Id, Branch_Code, User_Id, Product_Description, Total_Tenure, Branch_Name, Customer_Code, Customer_Account_Number, 
                                                                 Creator_Location_Id)
    SELECT        appCTE.Process_Instance_ID, appCTE.account_Application_ID, appCTE.Company_Branch_Id, appCTE.Account_Application_Number, appCTE.Application_Status_Lkp, appCTE.Creator_Id, appCTE.Creator,appCTE.Creator_Name, 
                              appCTE.account_opening_request_date, appCTE.Customer_Master_Id, appCTE.National_Identifier_Value, appCTE.Status, appCTE.Customer_Name, appCTE.Product_Name, appCTE.Product_Id, appCTE.Branch_Code, 
                              appCTE.User_Id, appCTE.Product_Description, appCTE.Total_Tenure, appCTE.Branch_Name, appCTE.Customer_Code, appCTE.Customer_Account_Number, appCTE.Creator_Location_Id, inboxUser.User_ID AS Inbox_User_ID, 
                              (CASE WHEN Total_Rows > 1 THEN 'Multiple Users' ELSE inboxUser.User_Name END) AS Inbox_User,(CASE WHEN Total_Rows > 1 THEN 'Multiple Users' ELSE inboxUser.First_Name +' '+inboxUser.Last_Name END) AS Inbox_Name
     FROM            appCTE AS appCTE LEFT OUTER JOIN
                              dbo.WorkflowProcessInstance AS wfInstance ON wfInstance.Id = appCTE.Process_Instance_ID LEFT OUTER JOIN
                              dbo.WorkflowInbox AS wfInbox ON wfInbox.ProcessId = appCTE.Process_Instance_ID AND NOT EXISTS
                                  (SELECT        1 AS Expr1
                                    FROM            dbo.WorkflowInbox AS wfInboxTemp
                                    WHERE        (ProcessId = appCTE.Process_Instance_ID) AND (Id > wfInbox.Id)) LEFT OUTER JOIN
                              dbo.TmX_User AS inboxUser ON inboxUser.User_ID = wfInbox.IdentityId LEFT OUTER JOIN
                              dbo.TmX_User_Role_Mapping AS map ON map.User_Id = inboxUser.User_ID
GO
/* === dbo.TmX_Address_Geography_Self_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Address_Geography_Self_VW] AS  SELECT dbo.TmX_Address_Geography.Address_Geography_Id AS City_Id, dbo.TmX_Address_Geography.Geography_Name AS City_Name, TmX_Address_Geography_1.Address_Geography_Id AS Province_Id, TmX_Address_Geography_1.Geography_Name AS Province_Name, TmX_Address_Geography_2.Address_Geography_Id AS Country_Id, TmX_Address_Geography_2.Geography_Name AS Country_Name FROM dbo.TmX_Address_Geography AS TmX_Address_Geography_1   INNER JOIN   dbo.TmX_Address_Geography AS TmX_Address_Geography_2 ON TmX_Address_Geography_1.Parent_Geography_Id = TmX_Address_Geography_2.Address_Geography_Id   INNER JOIN   dbo.TmX_Address_Geography ON TmX_Address_Geography_1.Address_Geography_Id = dbo.TmX_Address_Geography.Parent_Geography_Id

GO
/* === dbo.TmX_Application_Deviation_VW (VIEW) === */
CREATE VIEW TmX_Application_Deviation_VW
AS
SELECT        dev.Created_By AS Creator, dev.Rule_Name, dev.Rule_Message, approval.Action_Type_Lkp_ID AS [Deviation_Action], approval.Approval_User_ID AS [User_ID], 
                         dev.Transaction_ID, dev.Module_Code, approval.Application_Deviation_Approval_ID AS [Approval_ID], dev.Application_Deviation_ID AS [Deviation_ID]
FROM            dbo.TmX_Application_Deviation AS dev INNER JOIN
                         dbo.TmX_Application_Deviation_Approval AS approval 
						 ON dev.Application_Deviation_ID = approval.Application_Deviation_ID

GO
/* === dbo.TmX_Application_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_Application_VW]
AS
SELECT        ISNULL(ROW_NUMBER() OVER (ORDER BY 
                             (SELECT        1)), 0) AS RowNumber, Application_Type, Mobile_ID, Process_Instance_ID, Application_ID, Company_Branch_Id, Application_Number, Application_Status_Lkp, Creator_Id, Is_Attached, Application.Product_Id, 
Application_Date, User_Id, Total_Tenure, Approved_Amount, Total_Recieiveable_Amount, Requested_Amount, Created_Date, Last_Updated_Date, Account_Name, Account_Type_Lkp, Customer_Account_Number, Creator,Creator_Name, 
Creator_Location_ID, Customer_Master_Id, National_Identifier_Value, Customer_Name, Customer_Contact_Num, Customer_Code, Full_Name, Product_Name, Product_Description, Branch_Code, Branch_Name, Branch_Phone_Number, 
/*Branch_Address,  */ Current_State, Inbox_User_ID, Inbox_User,Inbox_Name, /*Inbox_User_Role_ID,  */ Status, Client_Reference_Number, Comments, Process_Id,Transition_Time
FROM            (SELECT        account.Mobile_ID, account.Process_Instance_ID, 
account.account_Application_ID AS Application_ID, 
account.Company_Branch_Id, account.Account_Application_Number AS Application_Number, 
account.Account_Name, dbo.tmX_Account.Account_Type_Lkp, account.Application_Status_Lkp, 
account.User_Id AS Creator_Id, account.Created_By AS Creator,
dbo.TmX_User.First_Name +' '+dbo.TmX_User.Last_Name AS Creator_Name, 
dbo.TmX_User.Location_ID AS Creator_Location_ID, 
customer.Customer_Master_Id, customer.National_Identifier_Value, dbo.TmX_Lookup.Visible_Value AS Status, customer.Customer_Name AS Customer_Name, customer.Customer_Code AS Customer_Code, 
customer.udf_data AS Customer_Contact_Num, TRIM(concat(TRIM(person.Person_First_Name), ' ',(SELECT        JSON_VALUE(customer.udf_data, '$.FatherFirstName')), ' ', TRIM(person.Person_Middle_Name), ' ', LTRIM(person.Person_Last_Name))) AS Full_Name, 
dbo.TmX_Product.Product_Name, 
account.Product_Id, account.account_opening_request_date AS Application_Date, 
dbo.TmX_Company_Branch.Branch_Code, account.User_Id, dbo.TmX_Product.Product_Description, 
'0' AS Total_Tenure,  dbo.TmX_Company_Branch.Branch_Name, dbo.Tmx_Company_Branch.Branch_Phone_Number_1 AS Branch_Phone_Number, /*dbo.TmX_Address.Address_Line_1 As Branch_Address,  */ 
NULL AS Approved_Amount, NULL AS Total_Recieiveable_Amount, NULL AS Requested_Amount, wfInstnace.StateName AS Current_State, inboxUsr.User_ID AS Inbox_User_ID, inboxUsr.User_Name AS Inbox_User, 
inboxUsr.First_Name +' '+inboxUsr.Last_Name AS Inbox_Name,
account.Created_Date, account.Last_Updated_Date, account.Account_Number AS Customer_Account_Number, 'AccountApplication' AS Application_Type, 
account.Is_Attached, NULL AS Client_Reference_Number, txlar.Comments, wfInstnace.Id AS 'Process_Id',wfHistory.transTime AS 'Transition_Time'
FROM            
dbo.TmX_account_Application AS account 
INNER JOIN dbo.WorkflowProcessInstance AS wfInstnace ON account.Process_Instance_Id = wfInstnace.RootProcessId
Inner JOIN dbo.WorkflowInbox AS wfInbox ON wfInstnace.Id = wfInbox.ProcessId
INNER JOIN dbo.TmX_Product ON dbo.TmX_Product.Product_ID = account.Product_Id 
INNER JOIN dbo.TmX_User ON dbo.TmX_User.User_ID = account.User_Id 
INNER JOIN dbo.TmX_Customer_Master AS customer ON customer.account_Application_Id = account.account_Application_ID 
LEFT OUTER JOIN dbo.TmX_Account ON dbo.tmX_Account.Account_Application_ID = account.Account_Application_ID 
LEFT OUTER JOIN dbo.TmX_Customer_Detail ON dbo.TmX_Customer_Detail.customer_master_id = customer.customer_master_id 
LEFT OUTER JOIN dbo.TmX_Person person ON person.person_id = dbo.TmX_Customer_Detail.person_id 
INNER JOIN dbo.TmX_Lookup ON dbo.TmX_Lookup.Lookup_ID = account.Application_Status_Lkp 
INNER JOIN dbo.TmX_Company_Branch ON dbo.TmX_Company_Branch.Company_Branch_Id = account.Company_Branch_Id 
INNER JOIN dbo.TmX_User AS inboxUsr ON wfInbox.IdentityId = inboxUsr.User_Id 
 LEFT JOIN (SELECT max(rem.Loan_Application_Remark_ID) AS remarkId,rem.Account_Application_ID FROM dbo.TmX_Loan_Application_Remark rem GROUP BY rem.Account_Application_ID) remark ON remark.Account_Application_ID = account.Account_Application_ID
 LEFT JOIN dbo.TmX_Loan_Application_Remark txlar ON remark.remarkId = txlar.Loan_Application_Remark_ID
 LEFT JOIN (SELECT max(wfhist.TransitionTime) AS transTime,wfhist.ProcessId FROM dbo.WorkflowProcessTransitionHistory wfhist Where wfhist.TriggerName not in ('SetState') GROUP BY wfhist.ProcessId) wfHistory ON wfHistory.ProcessId = account.Process_Instance_Id
 
                          UNION
                          SELECT        trans.Mobile_ID, Trans.Process_Instance_Id AS Process_Instance_ID, trans.Transaction_ID AS Application_ID, trans.Company_Branch_Id, trans.Transaction_Number AS Application_Number, NULL 
                                                   AS Account_Name, NULL AS Account_Type_Lkp, trans.Transaction_Status_Lkp AS Application_Status_Lkp, trans.User_Id AS Creator_Id, trans.Created_By AS Creator,usr.First_Name +' '+usr.Last_Name AS Creator_Name, usr.Location_ID AS Creator_Location_ID, 
                                                   cust.Customer_Master_Id, cust.National_Identifier_Value, lkp.Visible_Value AS Status, cust.Customer_Name, cust.Customer_Code, cust.udf_data AS Customer_Contact_Num, cust.Customer_Name AS Full_Name, 
                                                   prod.Product_Name, trans.Product_Id, trans.Transaction_Date AS Application_Date, branch.Branch_Code, trans.User_Id, prod.Product_Description, NULL AS Total_Tenure, branch.Branch_Name, 
                                                   branch.Branch_Phone_Number_1 AS Branch_Phone_Number, NULL AS Approved_Amount, NULL AS Total_Recieiveable_Amount, NULL AS Requested_Amount, wfInstnace.StateName AS Current_State, 
                                                   inboxUsr.User_ID AS Inbox_User_ID, inboxUsr.User_Name AS Inbox_User,inboxUsr.First_Name +' '+inboxUsr.Last_Name AS Inbox_Name, trans.Created_Date, trans.Last_Updated_Date, NULL AS Customer_Account_Number, 'TradeRepository' AS Application_Type, 
                                                   '' AS Is_Attached, trans.Client_Reference_Number, NULL AS Comments,wfInstnace.Id AS 'Process_Id',wfHistory.transTime AS 'Transition_Time'
                          FROM            TmX_Transaction trans INNER JOIN
                                                   TmX_Customer_Master cust ON cust.Transaction_ID = trans.Transaction_ID INNER JOIN
                                                   TmX_Product prod ON prod.Product_Id = trans.Product_Id LEFT OUTER JOIN
                                                   dbo.TmX_Company_Branch branch ON branch.Company_Branch_Id = trans.Company_Branch_Id LEFT OUTER JOIN
                                                   dbo.TmX_User usr ON usr.User_ID = trans.User_Id LEFT OUTER JOIN
                                                   dbo.WorkflowProcessInstance AS wfInstnace ON trans.Process_Instance_Id = wfInstnace.RootProcessId LEFT OUTER JOIN
                                                   dbo.WorkflowInbox AS wfInbox ON trans.Process_Instance_Id = wfInbox.ProcessId LEFT OUTER JOIN
                                                   dbo.TmX_User AS inboxUsr ON wfInbox.IdentityId = inboxUsr.User_Id INNER JOIN
                                                   dbo.TmX_Lookup lkp ON lkp.Lookup_ID = trans.Transaction_Status_Lkp INNER JOIN
                                                   dbo.TmX_Lookup transLkp ON transLkp.Lookup_ID = trans.Transaction_Type_Lkp
                                                   LEFT JOIN (SELECT max(wfhist.TransitionTime) AS transTime,wfhist.ProcessId FROM dbo.WorkflowProcessTransitionHistory wfhist Where wfhist.TriggerName not in ('SetState') GROUP BY wfhist.ProcessId) wfHistory ON wfHistory.ProcessId = trans.Process_Instance_Id
                          UNION

SELECT        loan.Mobile_ID, loan.Process_Instance_ID, loan.Loan_Application_ID AS Application_ID, 
loan.Company_Branch_Id, loan.Loan_Application_Number AS Application_Number, NULL AS Account_Name, 
NULL AS Account_Type_Lkp, loan.Application_Status_Lkp, loan.User_Id AS Creator_Id, loan.Created_By AS Creator,
usr.First_Name +' '+usr.Last_Name AS Creator_Name, usr.Location_ID AS Creator_Location_ID, 
customer.Customer_Master_Id, customer.National_Identifier_Value, dbo.TmX_Lookup.Visible_Value AS Status,
 customer.Customer_Name AS Customer_Name, customer.Customer_Code AS Customer_Code, 
'' AS Customer_Contact_Num, TRIM(concat(TRIM(person.Person_First_Name), ' ', (SELECT        JSON_VALUE(customer.udf_data, '$.FatherFirstName')), ' ', TRIM(person.Person_Middle_Name), ' ', LTRIM(person.Person_Last_Name))) AS Full_Name, 
dbo.TmX_Product.Product_Name, loan.Loan_Product_Id AS Product_Id, loan.Loan_Application_Date AS Application_Date, 
dbo.TmX_Company_Branch.Branch_Code, loan.User_Id, dbo.TmX_Product.Product_Description, loan.Total_Installments AS Total_Tenure, 
dbo.TmX_Company_Branch.Branch_Name, dbo.Tmx_Company_Branch.Branch_Phone_Number_1 AS Branch_Phone_Number, 
loan.Approved_Loan_Amount AS Approved_Amount, loan.Total_Recieiveable_Amount AS Total_Recieiveable_Amount, 
loan.Requested_Loan_Amount AS Requested_Amount, wfInstnace.StateName AS Current_State, 
inboxUsr.User_ID AS Inbox_User_ID, inboxUsr.User_Name AS Inbox_User, inboxUsr.First_Name +' '+inboxUsr.Last_Name AS Inbox_Name,
loan.Created_Date, loan.Last_Updated_Date, NULL AS Customer_Account_Number, 'LoanApplication' AS Application_Type, loan.Is_Attached, 
loan.Client_Reference_Number AS Client_Reference_Number, txlar.Comments,wfInstnace.Id AS 'Process_Id' , wfHistory.transTime AS 'Transition_Time'
FROM            dbo.TmX_Loan_Application AS loan 
 
 INNER JOIN dbo.WorkflowProcessInstance AS wfInstnace ON  loan.Process_Instance_Id = wfInstnace.RootProcessId 
 INNER JOIN dbo.WorkflowInbox AS wfInbox ON wfInstnace.Id = wfInbox.ProcessId 
INNER JOIN dbo.TmX_Product ON dbo.TmX_Product.Product_ID = loan.Loan_Product_Id
INNER JOIN  dbo.TmX_User usr ON usr.User_ID = loan.User_Id 
INNER JOIN dbo.TmX_Customer_Master AS customer ON customer.Loan_Application_Id = loan.Loan_Application_ID 
INNER JOIN   dbo.TmX_Lookup ON dbo.TmX_Lookup.Lookup_ID = loan.Application_Status_Lkp
INNER JOIN  dbo.TmX_Company_Branch ON dbo.TmX_Company_Branch.Company_Branch_Id = loan.Company_Branch_Id 
LEFT OUTER JOIN dbo.TmX_Customer_Detail ON dbo.TmX_Customer_Detail.customer_master_id = customer.customer_master_id 
LEFT OUTER JOIN dbo.TmX_Person person ON person.person_id = dbo.TmX_Customer_Detail.person_id 
 LEFT OUTER JOIN dbo.TmX_User AS inboxUsr ON wfInbox.IdentityId = inboxUsr.User_Id
 LEFT JOIN (SELECT max(rem.Loan_Application_Remark_ID) AS remarkId,rem.Loan_Application_ID FROM dbo.TmX_Loan_Application_Remark rem GROUP BY rem.Loan_Application_ID) remark ON remark.Loan_Application_ID = loan.Loan_Application_ID
 LEFT JOIN (SELECT max(wfhist.TransitionTime) AS transTime,wfhist.ProcessId FROM dbo.WorkflowProcessTransitionHistory wfhist Where wfhist.TriggerName not in ('SetState') GROUP BY wfhist.ProcessId) wfHistory ON wfHistory.ProcessId = loan.Process_Instance_Id
 LEFT JOIN dbo.TmX_Loan_Application_Remark txlar ON remark.remarkId = txlar.Loan_Application_Remark_ID
 ) AS Application
GO
/* === dbo.TmX_Audit_Trail_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Audit_Trail_VW]
AS
SELECT        loan.Loan_Application_ID, loan.Loan_Application_Number, dbo.TmX_Customer_Master.Customer_Master_Id, dbo.TmX_Customer_Master.National_Identifier_Value, dbo.TmX_Lookup.Visible_Value AS Status, 
                         dbo.TmX_Customer_Master.Customer_Name, auditTrail.User_Id, auditTrail.Created_Date, auditTrail.Location_ID, auditTrail.Event_Name, geo.Track_Time, auditTrail.Event_Start_Time, auditTrail.Event_End_Time, 
                         DATEDIFF(MINUTE, auditTrail.Event_Start_Time, auditTrail.Event_End_Time) AS Trasit_Time, geo.Longitude, geo.Latitude
FROM            dbo.TmX_Audit_Trail AS auditTrail LEFT OUTER JOIN
                         dbo.TmX_Loan_Application AS loan ON auditTrail.Loan_Application_Id = loan.Loan_Application_ID LEFT OUTER JOIN
                         dbo.TmX_Customer_Master ON dbo.TmX_Customer_Master.Loan_Application_Id = loan.Loan_Application_ID LEFT OUTER JOIN
                         dbo.TmX_Lookup ON dbo.TmX_Lookup.Lookup_Id = auditTrail.Application_Status_Lkp AND 
						 dbo.TmX_Lookup.Lookup_Type = 'APPLICATION_STATUS' INNER JOIN
                         dbo.TmX_Geo_Tracking AS geo ON auditTrail.Geo_Tracking_Id = geo.Geo_Tracking_ID

GO
/* === dbo.TmX_Company_Branch_Detail_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Company_Branch_Detail_VW]
AS
SELECT        dbo.TmX_Company_Branch.Company_Branch_Id, dbo.TmX_Company_Branch.Branch_Code, dbo.TmX_Company_Branch.Branch_Name, dbo.TmX_Company_Branch.Company_Id, dbo.TmX_Company_Branch.Created_Date, 
                         dbo.TmX_Company_Branch.Branch_Description, dbo.TmX_Company_Branch.Location_Id, dbo.TmX_Company_Branch.Branch_Phone_Number_1, dbo.TmX_Company_Branch.Branch_Phone_Number_2, 
                         dbo.TmX_Company_Branch.Effective_Start_Date, dbo.TmX_Company_Branch.Effective_End_Date, dbo.TmX_User.User_ID, dbo.TmX_User.Parent_User_ID, dbo.TmX_User.User_Name, dbo.TmX_User.First_Name, 
                         dbo.TmX_User.Designation_Lkp_ID, dbo.TmX_User.Email_Address, dbo.TmX_User.User_Type_Lkp_ID, dbo.TmX_User.Effective_Start_Date AS User_Effective_Start_Date, 
                         dbo.TmX_User.Effective_End_Date AS User_Effective_End_Date, ISNULL(dbo.TmX_Role.Role_ID, - 1) AS Role_Id, ISNULL(dbo.TmX_Role.Role_Name, 'N/A') AS Role_Name, 
                         (CASE WHEN dbo.TmX_Company_Branch.Effective_Start_Date <= GetUTCDate() AND dbo.TmX_Company_Branch.Effective_End_Date >= GetUTCDate() THEN 'Active' ELSE 'Inactive' END) AS Status
FROM            dbo.TmX_Company_Branch LEFT OUTER JOIN
                         dbo.TmX_User INNER JOIN
                         dbo.TmX_Company_Branch_Users_Mapping ON dbo.TmX_User.User_ID = dbo.TmX_Company_Branch_Users_Mapping.User_Id INNER JOIN
                         dbo.TmX_User_Role_Mapping ON dbo.TmX_User.User_ID = dbo.TmX_User_Role_Mapping.User_Id INNER JOIN
                         dbo.TmX_Role ON dbo.TmX_User_Role_Mapping.Role_Id = dbo.TmX_Role.Role_ID AND dbo.TmX_Role.Role_Name = 'BM' ON 
                         dbo.TmX_Company_Branch.Company_Branch_Id = dbo.TmX_Company_Branch_Users_Mapping.Company_Branch_ID AND dbo.TmX_Company_Branch_Users_Mapping.Effective_Start_Date <= GetUTCDate() AND 
                         dbo.TmX_Company_Branch_Users_Mapping.Effective_End_Date > GetUTCDate() AND dbo.TmX_User.Effective_Start_Date <= GetUTCDate() AND dbo.TmX_User.Effective_End_Date > GetUTCDate()

GO
/* === dbo.TmX_Company_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Company_VW]
AS
SELECT        dbo.TmX_Company.Company_Name, dbo.TmX_Company.Company_Code, dbo.TmX_Entity_Contact_Person.Phone_Number_1, dbo.TmX_Entity_Contact_Person.Contact_Person_Name, 
                         dbo.TmX_Company.Company_Type_Lkp_ID, dbo.TmX_Company.Company_Classification_Lkp_ID, dbo.TmX_Company.Effective_Start_Date, dbo.TmX_Company.Effective_End_Date, dbo.TmX_Company.Company_ID, 
                         (CASE WHEN dbo.TmX_Company.Effective_Start_Date <= GetUTCDate() AND dbo.TmX_Company.Effective_End_Date >= GetUTCDate() THEN 'Active' WHEN dbo.TmX_Company.Effective_Start_Date >= GetUTCDate() 
                         THEN 'Pending' ELSE 'Inactive' END) AS Status
FROM            dbo.TmX_Entity_Contact_Person RIGHT OUTER JOIN
                         dbo.TmX_Company ON dbo.TmX_Entity_Contact_Person.Entity_Reference_Id = dbo.TmX_Company.Company_ID

GO
/* === dbo.TmX_Currency_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_Currency_VW] AS
SELECT 
	curr.Currency_ID, 
	curr.Currency_Code ,
	curr.Currency_Symbol ,
	curr.Currency_Description,
	curr.Effective_Start_Date,
	curr.Effective_End_Date,
	CASE
		WHEN curr.Active_Flag = 1 THEN 'Active'
		ELSE 'Inactive'
	END AS 'Status' , rate.Base_Factor 
FROM dbo.TmX_Currency curr
LEFT OUTER JOIN TmX_Currency_Rate rate ON rate.Currency_ID = curr.Currency_ID AND rate.Active_Flag = 1

GO
/* === dbo.TmX_Customer_Information_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_Customer_Information_VW]
AS
SELECT        
cMaster.Customer_Master_Id, 
cMaster.Customer_Name, 
cMaster.National_Identifier_Value,
lkp.Visible_Value, 
pAddCont.Contact_Number, 
compBrnch.Company_Branch_Id,
person.Person_Date_Of_Birth,
txo.Organization_Name,
txo.Organization_Id,
CASE WHEN compBrnch.Branch_Name IS NULL THEN 'N/A' ELSE compBrnch.Branch_Name END AS Branch_Name, 
cMaster.Effective_Start_Date, 
cMaster.Effective_End_Date,
(CASE WHEN cMaster.Effective_Start_Date <= GETUTCDATE() AND cMaster.Effective_End_Date >= GETUTCDATE() then 'Active'
						 WHEN cMaster.Effective_Start_Date >= GETUTCDATE() then 'Pending'
						 ELSE 'Inactive' END) AS Status,
ls.Salary as Last_Salary,
((Convert(decimal,(isnull(ls.Salary,0))) * 0.5)-Isnull(outstandingList.outstanding_amount,0)) as Suggested_Amount,
Isnull(outstandingList.outstanding_amount,0) as Outstanding_amount 
FROM            dbo.TmX_Customer_Master cMaster 
Inner JOIN dbo.TmX_Lookup lkp ON cMaster.National_ID_Type_Lkp = lkp.Lookup_ID and cMaster.Is_SA_User = 1
INNER JOIN TmX_Customer_Detail cDetail on cDetail.Customer_Master_Id = cMaster.Customer_Master_Id 
LEFT JOIN dbo.TmX_Loan_Application loanApp on cMaster.Loan_Application_Id = loanApp.Loan_Application_ID
LEFT JOIN dbo.TmX_Person person ON  cDetail.Person_ID = person.Person_ID 
LEFT JOIN TmX_Person_To_Address_Mapping pAddMap on  person.Person_ID =pAddMap.Person_ID 
LEFT JOIN TmX_Person_Address_Contact pAddCont on  pAddMap.Person_To_Address_Map_ID =pAddCont.Person_To_Address_Map_ID
LEFT OUTER JOIN dbo.TmX_Company_Branch compBrnch on  loanApp.Company_Branch_Id = compBrnch.Company_Branch_Id
Left join dbo.TmX_Customer_Organization_Relation_Mapping corm on cmaster.Customer_Master_id = corm.Customer_Master_Id
left join dbo.tmx_organization txo on txo.Organization_id = txo.organization_id 
Left join (Select ts.salary,ts.Customer_Master_Id,ts.Salary_Id from dbo.TmX_Salaries ts where Salary_id in (select max(salary_id) from dbo.TmX_Salaries group by Customer_Master_Id)) As ls on ls.customer_master_id = cMaster.Customer_Master_Id
Left join (Select Sum(Total_Amount) as Outstanding_Amount,Customer_Master_Id from dbo.TmX_Smart_Advance 
where Status_Lkp_Id in (select lookup_id from dbo.TmX_Lookup where lookup_type ='ADVANCE_STATUS' and hidden_value like 'OUTSTANDING')
GROUP by Customer_Master_Id) as outstandingList on outstandingList.Customer_Master_Id = cMaster.Customer_Master_Id
GO
/* === dbo.TmX_Device_User_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Device_User_VW]
AS
SELECT        device.Device_ID, device.Device_Name, TUser.User_ID, TUser.Parent_User_ID, CASE WHEN TUser.User_Name IS NULL THEN '0' ELSE TUser.User_Name END AS User_Name, device.Device_IMEI, device.Phone_Number_1, 
                         device.Device_Identifier, device.Effective_Start_Date, device.Effective_End_Date, devicedtl.Device_Make, devicedtl.Device_Model_Name, devicedtl.Camera_Resolution, devicedtl.SIM_Count, devicedtl.Camera_Enable_Flag, 
                         devicedtl.Printing_Enable_Flag, devicedtl.NFC_Enable_Flag, devicedtl.Bluetooth_Enable_Flag, devicedtl.Screen_Resolution, devicedtl.Screen_Size, devicedtl.Device_OS_Version, devicedtl.GPS_Enable_Flag, 
                         devicedtl.External_Storage_Size, devicedtl.Internal_Storage_Size, devicedtl.CDMA_Flag, device.Tenant_ID AS Device_Tenant_Id, devicedtl.Tablet_Flag, devicedtl.Phone_Number_2, 
                         device.Device_Type_Lkp_ID AS Device_Type_Lkp, devicedtl.Device_Mobile_Internet, devicedtl.Expandable_Storage_Flag, TUser.First_Name, TUser.Middle_Name, TUser.Last_Name, TUser.Email_Address, 
                         TUser.Effective_Start_Date AS User_Effective_Start_Date, TUser.Effective_End_Date AS User_Effective_End_Date, TUser.Tenant_ID AS User_Tenant_Id, TUser.Location_ID AS User_Location_Id, 
                         TUser.Address_ID AS User_Address_Id, UD.User_Device_Id AS UD_User_Device_Id, UD.Effective_Start_Date AS UD_Effective_Start_Date, UD.Effective_End_Date AS UD_Effective_End_Date, 
                         UD.Created_By AS UD_Created_By, UD.Device_Id AS Device_Id_From_User, UD.Created_Date AS UD_Created_Date, UD.Last_Updated_By AS UD_Last_Updated_By, UD.Last_Updated_Date AS UD_Last_Updated_Date, 
                         (CASE WHEN device.Effective_Start_Date <= GetUTCDate() AND device.Effective_End_Date >= GetUTCDate() THEN 'Active' WHEN device.Effective_Start_Date >= GetUTCDate() THEN 'Pending' ELSE 'Inactive' END) 
                         AS Status
FROM            dbo.TmX_Device AS device INNER JOIN
                         dbo.TmX_Device_Detail AS devicedtl ON device.Device_ID = devicedtl.Device_ID LEFT OUTER JOIN
                         dbo.TmX_User_Device AS UD ON UD.Device_Id = device.Device_ID AND (UD.Effective_Start_Date <= GetUTCDate() AND UD.Effective_End_Date >= GetUTCDate() OR
                         UD.Effective_Start_Date > GetUTCDate() AND UD.Effective_End_Date >= UD.Effective_Start_Date) LEFT OUTER JOIN
                         dbo.TmX_User AS TUser ON TUser.User_ID = UD.User_Id

GO
/* === dbo.TmX_Geofence_VW (VIEW) === */
CREATE VIEW dbo.TmX_Geofence_VW
AS
SELECT DISTINCT dbo.TmX_Location.Location_ID, dbo.TmX_Location.Location_Name, dbo.TmX_Location.Location_Code, COUNT(dbo.TmX_Geofence.Geofence_ID) AS Geofence_Count
FROM            dbo.TmX_Geofence INNER JOIN
                         dbo.TmX_Location ON dbo.TmX_Geofence.Location_ID = dbo.TmX_Location.Location_ID
GROUP BY dbo.TmX_Location.Location_ID, dbo.TmX_Location.Location_Name, dbo.TmX_Location.Location_Code

GO
/* === dbo.TmX_Information_Icon_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Information_Icon_VW]
AS
SELECT        dbo.TmX_User.User_Name, dbo.TmX_User.User_Id, dbo.TmX_Location.Location_Id, dbo.TmX_Location.Location_Name, dbo.TmX_Geofence.Geofence_Id, 
                         dbo.TmX_Geofence.Geofence_Name, dbo.TmX_Company_Branch.Company_Branch_Id, dbo.TmX_Company_Branch.Branch_Name,dbo.TmX_Company_Branch.Branch_Code, TmX_Company_Branch.Branch_Phone_Number_1 AS BranchPhone
FROM            dbo.TmX_User LEFT OUTER JOIN
                         dbo.TmX_Company_Branch_Users_Mapping ON dbo.TmX_Company_Branch_Users_Mapping.User_Id = dbo.TmX_User.User_Id LEFT OUTER JOIN
                         dbo.TmX_Company_Branch ON 
                         dbo.TmX_Company_Branch.Company_Branch_Id = dbo.TmX_Company_Branch_Users_Mapping.Company_Branch_Id LEFT OUTER JOIN
                         dbo.TmX_Location ON dbo.TmX_Location.Location_Id = dbo.TmX_User.Location_Id LEFT OUTER JOIN
                         dbo.TmX_Geofence ON dbo.TmX_Geofence.Location_Id = dbo.TmX_Location.Location_Id
WHERE        (dbo.TmX_Location.Effective_Start_Date < GETUTCDATE()) AND (dbo.TmX_Location.Effective_End_Date > GETUTCDATE()) AND 
                         (dbo.TmX_Company_Branch_Users_Mapping.Effective_Start_Date < GETUTCDATE()) AND 
                         (dbo.TmX_Company_Branch_Users_Mapping.Effective_End_Date > GETUTCDATE())

GO
/* === dbo.TmX_Lead_VW (VIEW) === */
  
CREATE view [dbo].[TmX_Lead_VW]     
as    
SELECT   
 txl.Lead_Id, 
 ( CASE WHEN txl.Is_Converted = 1 THEN 'Yes' ELSE 'No' END) as Is_Converted, txl.Created_By,txl.Created_Date, txl.Application_ID,txl.Conversion_Date,   
 txl.Lead_Generator_Lkp,g_lkp.Visible_Value as Generated_From,  
 txl.Lead_Type_Lkp,lead_lkp.Visible_Value AS Lead_Type,  
 CONCAT(txld.Name,' ', txld.Father_Name, ' ', txld.Last_Name) AS Full_Name, txld.National_Id_Value  
  
FROM dbo.TmX_Lead txl   
INNER JOIN dbo.TmX_Lead_Detail txld ON txl.Lead_Detail_ID = txld.Lead_Detail_Id  
LEFT JOIN dbo.TmX_Lookup g_lkp ON txl.Lead_Generator_Lkp = g_lkp.Lookup_ID  
LEFT JOIN dbo.TmX_Lookup lead_lkp ON txl.Lead_Type_Lkp = lead_lkp.Lookup_ID

GO
/* === dbo.TmX_Loan_App_Branch_Report_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Loan_App_Branch_Report_VW] AS  SELECT comp.Branch_Name, sub.ApplicationCount FROM TmX_Company_Branch AS comp JOIN (  SELECT  COUNT(*)  AS ApplicationCount, Company_Branch_Id FROM TmX_Loan_Application WHERE Loan_Application_Date =  CONVERT(date,  GetDate( )) GROUP BY Company_Branch_Id ) AS sub  ON comp.Company_Branch_Id = sub.Company_Branch_Id

GO
/* === dbo.TmX_Loan_Application_Detail_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Loan_Application_Detail_VW]  AS
WITH appCTE AS 
(SELECT  Distinct
                Process_Instance_ID, Loan_Application_ID, Company_Branch_Id, Loan_Application_Number, Application_Status_Lkp, Creator_Id, Creator,Creator_Name, 
				Creator_Location_ID, Customer_Master_Id, National_Identifier_Value, 
                Status, Customer_Name, Full_Name, Product_Name, Loan_Product_Id, Loan_Application_Date, Branch_Code, User_Id, Product_Description, Total_Tenure, Branch_Name, Approved_Loan_Amount, 
                Total_Recieiveable_Amount, Created_Date, Last_Updated_Date, Total_Installments, Installment_Amount
FROM            
	(SELECT        loan.Process_Instance_Id AS Process_Instance_ID, loan.Loan_Application_ID, loan.Company_Branch_Id, loan.Loan_Application_Number, loan.Application_Status_Lkp, loan.User_Id AS Creator_Id,
 
                                                                    usr.User_Name AS Creator,usr.First_Name +' '+usr.Last_Name AS Creator_Name, 
																	ISNULL(usr.Location_ID,branch.Location_ID) AS Creator_Location_ID, cust.Customer_Master_Id, cust.National_Identifier_Value, lkp.Visible_Value AS Status, cust.Customer_Name, 
               Customer_Name AS Full_Name, pro.Product_Name, 
                loan.Loan_Product_Id, loan.Loan_Application_Date, branch.Branch_Code, loan.User_Id, pro.Product_Description, loan.Total_Installments AS Total_Tenure, branch.Branch_Name, 
                loan.Approved_Loan_Amount, loan.Total_Recieiveable_Amount, loan.Created_Date, loan.Last_Updated_Date, loan.Total_Installments, loan.Installment_Amount
FROM            dbo.TmX_Loan_Application AS loan INNER JOIN
                dbo.TmX_Product AS pro ON pro.Product_ID = loan.Loan_Product_Id INNER JOIN
                dbo.TmX_User AS usr ON usr.User_ID = loan.User_Id INNER JOIN
                dbo.TmX_Customer_Master AS cust ON cust.Loan_Application_Id = loan.Loan_Application_ID INNER JOIN
                dbo.TmX_Customer_Detail AS custDtl ON custDtl.Customer_Master_Id = cust.Customer_Master_Id INNER JOIN
                dbo.TmX_Person AS person ON person.Person_ID = custDtl.Person_ID INNER JOIN
                dbo.TmX_Lookup AS lkp ON lkp.Lookup_ID = loan.Application_Status_Lkp INNER JOIN
                dbo.TmX_Company_Branch AS branch ON branch.Company_Branch_Id = loan.Company_Branch_Id LEFT OUTER JOIN
                dbo.WorkflowInbox AS wfInbox ON loan.Process_Instance_Id = wfInbox.ProcessId
UNION ALL
SELECT        loan.Process_Instance_Id AS Process_Instance_ID, loan.Loan_Application_ID, loan.Company_Branch_Id, loan.Loan_Application_Number, loan.Application_Status_Lkp, loan.User_Id AS Creator_Id, 
                usr.User_Name AS Creator,usr.First_Name +' '+usr.Last_Name AS Creator_Name, usr.Location_ID AS Creator_Location_ID, cust.Customer_Master_Id, cust.National_Identifier_Value, lkp.Visible_Value AS Status, cust.Customer_Name, 
                Customer_Name AS Full_Name, pro.Product_Name, 
                loan.Loan_Product_Id, loan.Loan_Application_Date, branch.Branch_Code, loan.User_Id, pro.Product_Description, loan.Total_Installments AS Total_Tenure, branch.Branch_Name, 
                loan.Approved_Loan_Amount, loan.Total_Recieiveable_Amount, loan.Created_Date, loan.Last_Updated_Date, loan.Total_Installments, loan.Installment_Amount
FROM            dbo.TmX_Loan_Application AS loan INNER JOIN
                dbo.TmX_Product AS pro ON pro.Product_ID = loan.Loan_Product_Id INNER JOIN
                dbo.TmX_User AS usr ON usr.User_ID = loan.User_Id INNER JOIN
                dbo.TmX_Smart_Advance AS advance ON advance.Loan_Application_ID = loan.Loan_Application_ID INNER JOIN
                dbo.TmX_Customer_Master AS cust ON advance.Customer_Master_Id = cust.Customer_Master_Id INNER JOIN
                dbo.TmX_Customer_Detail AS custDtl ON custDtl.Customer_Master_Id = cust.Customer_Master_Id INNER JOIN
                dbo.TmX_Person AS person ON person.Person_ID = custDtl.Person_ID INNER JOIN
                dbo.TmX_Lookup AS lkp ON lkp.Lookup_ID = loan.Application_Status_Lkp INNER JOIN
                dbo.TmX_Company_Branch AS branch ON branch.Company_Branch_Id = loan.Company_Branch_Id LEFT OUTER JOIN
                dbo.WorkflowInbox AS wfInbox ON loan.Process_Instance_Id = wfInbox.ProcessId
				) 
				AS loanApplication)
											
SELECT      ROW_NUMBER() OVER(ORDER BY appCTE.Loan_Application_ID ASC) AS 'Row_Number',  appCTE.Process_Instance_ID, appCTE.Loan_Application_ID, appCTE.Company_Branch_Id, appCTE.Loan_Application_Number, appCTE.Application_Status_Lkp, appCTE.Creator_Id, appCTE.Creator,appCTE.Creator_Name, 
        appCTE.Creator_Location_ID, appCTE.Customer_Master_Id, appCTE.National_Identifier_Value, appCTE.Status, appCTE.Customer_Name, appCTE.Full_Name, appCTE.Product_Name, appCTE.Loan_Product_Id, 
        appCTE.Loan_Application_Date, appCTE.Branch_Code, appCTE.User_Id, appCTE.Product_Description, appCTE.Total_Tenure, appCTE.Branch_Name, appCTE.Approved_Loan_Amount, appCTE.Total_Recieiveable_Amount, 
        wfInstance.StateName AS Current_State, inboxUser.User_ID AS Inbox_User_ID, 
        inboxUser.User_Name AS Inbox_User,
        inboxUser.First_Name +' '+inboxUser.Last_Name AS Inbox_Name,
        map.Role_Id AS Inbox_User_Role_ID, 
        appCTE.Created_Date, appCTE.Last_Updated_Date, appCTE.Total_Installments, appCTE.Installment_Amount,wfHistory.transTime AS 'Transition_Time'
FROM            appCTE LEFT OUTER JOIN
        dbo.WorkflowProcessInstance AS wfInstance ON wfInstance.Id = appCTE.Process_Instance_ID LEFT OUTER JOIN
        dbo.WorkflowInbox AS wfInbox ON wfInbox.ProcessId = appCTE.Process_Instance_ID 

            LEFT OUTER JOIN dbo.TmX_User AS inboxUser ON inboxUser.User_ID = wfInbox.IdentityId 
            LEFT OUTER JOIN dbo.TmX_User_Role_Mapping AS map ON map.User_Id = inboxUser.User_ID
        LEFT JOIN (SELECT max(wfhist.TransitionTime) AS transTime,wfhist.ProcessId FROM dbo.WorkflowProcessTransitionHistory wfhist Where wfhist.TriggerName not in ('SetState') GROUP BY wfhist.ProcessId) wfHistory ON wfHistory.ProcessId = appCTE.Process_Instance_Id
GO
/* === dbo.TmX_Loan_Application_Deviation_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_Loan_Application_Deviation_VW]
AS (SELECT dev.Created_By as 'Creator',
dev.Rule_Name as 'Rule Name',
dev.Rule_Message as 'Rule Message',
approval.Action_Type_Lkp_ID as 'Deviation Action',
approval.Approval_User_ID as UserId,
dev.Loan_Application_ID as LoanApplicationId,
dev.Account_Application_ID as AccountApplicationId,
approval.Loan_Application_Deviation_Approval_ID as ApprovalId,
dev.Loan_Application_Deviation_ID as DeviationId
FROM TmX_Loan_Application_Deviation dev 
INNER JOIN 
TmX_Loan_Application_Deviation_Approval approval 
on dev.Loan_Application_Deviation_ID = approval.Loan_Application_Deviation_ID 
)

GO
/* === dbo.TmX_Loan_Application_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_Loan_Application_VW]     
AS
WITH appCTE AS (SELECT DISTINCT 
                Process_Instance_ID, Loan_Application_ID, Company_Branch_Id, Loan_Application_Number, Application_Status_Lkp, Creator_Id, Creator,Creator_Name, 
				Creator_Location_ID, Customer_Master_Id, National_Identifier_Value, 
                Status, Customer_Name, Full_Name, Product_Name, Loan_Product_Id, Loan_Application_Date, Branch_Code, User_Id, Product_Description, Total_Tenure, Branch_Name, Approved_Loan_Amount, 
                Total_Recieiveable_Amount, Created_Date, Last_Updated_Date, Total_Installments, Installment_Amount, COUNT(*) AS Total_Rows
FROM            (SELECT        loan.Process_Instance_Id AS Process_Instance_ID, loan.Loan_Application_ID, loan.Company_Branch_Id, loan.Loan_Application_Number, loan.Application_Status_Lkp, loan.User_Id AS Creator_Id,
 
                                                                    usr.User_Name AS Creator,usr.First_Name +' '+usr.Last_Name AS Creator_Name, 
																	ISNULL(usr.Location_ID,branch.Location_ID) AS Creator_Location_ID, cust.Customer_Master_Id, cust.National_Identifier_Value, lkp.Visible_Value AS Status, cust.Customer_Name, 
                TRIM(CONCAT(TRIM(person.Person_First_Name), ' ',
                    (SELECT        JSON_VALUE(cust.udf_data, '$.FatherFirstName') AS Expr1), ' ', TRIM(person.Person_Middle_Name), ' ', LTRIM(person.Person_Last_Name))) AS Full_Name, pro.Product_Name, 
                loan.Loan_Product_Id, loan.Loan_Application_Date, branch.Branch_Code, loan.User_Id, pro.Product_Description, loan.Total_Installments AS Total_Tenure, branch.Branch_Name, 
                loan.Approved_Loan_Amount, loan.Total_Recieiveable_Amount, loan.Created_Date, loan.Last_Updated_Date, loan.Total_Installments, loan.Installment_Amount
FROM            dbo.TmX_Loan_Application AS loan INNER JOIN
                dbo.TmX_Product AS pro ON pro.Product_ID = loan.Loan_Product_Id INNER JOIN
                dbo.TmX_User AS usr ON usr.User_ID = loan.User_Id INNER JOIN
                dbo.TmX_Customer_Master AS cust ON cust.Loan_Application_Id = loan.Loan_Application_ID INNER JOIN
                dbo.TmX_Customer_Detail AS custDtl ON custDtl.Customer_Master_Id = cust.Customer_Master_Id INNER JOIN
                dbo.TmX_Person AS person ON person.Person_ID = custDtl.Person_ID INNER JOIN
                dbo.TmX_Lookup AS lkp ON lkp.Lookup_ID = loan.Application_Status_Lkp INNER JOIN
                dbo.TmX_Company_Branch AS branch ON branch.Company_Branch_Id = loan.Company_Branch_Id LEFT OUTER JOIN
                dbo.WorkflowInbox AS wfInbox ON loan.Process_Instance_Id = wfInbox.ProcessId
UNION ALL
SELECT        loan.Process_Instance_Id AS Process_Instance_ID, loan.Loan_Application_ID, loan.Company_Branch_Id, loan.Loan_Application_Number, loan.Application_Status_Lkp, loan.User_Id AS Creator_Id, 
                usr.User_Name AS Creator,usr.First_Name +' '+usr.Last_Name AS Creator_Name, usr.Location_ID AS Creator_Location_ID, cust.Customer_Master_Id, cust.National_Identifier_Value, lkp.Visible_Value AS Status, cust.Customer_Name, 
                TRIM( CONCAT(TRIM(person.Person_First_Name), ' ',
                    (SELECT        JSON_VALUE(cust.udf_data, '$.FatherFirstName') AS Expr1), ' ', TRIM(person.Person_Middle_Name), ' ', LTRIM(person.Person_Last_Name)) ) AS Full_Name, pro.Product_Name, 
                loan.Loan_Product_Id, loan.Loan_Application_Date, branch.Branch_Code, loan.User_Id, pro.Product_Description, loan.Total_Installments AS Total_Tenure, branch.Branch_Name, 
                loan.Approved_Loan_Amount, loan.Total_Recieiveable_Amount, loan.Created_Date, loan.Last_Updated_Date, loan.Total_Installments, loan.Installment_Amount
FROM            dbo.TmX_Loan_Application AS loan INNER JOIN
                dbo.TmX_Product AS pro ON pro.Product_ID = loan.Loan_Product_Id INNER JOIN
                dbo.TmX_User AS usr ON usr.User_ID = loan.User_Id INNER JOIN
                dbo.TmX_Smart_Advance AS advance ON advance.Loan_Application_ID = loan.Loan_Application_ID INNER JOIN
                dbo.TmX_Customer_Master AS cust ON advance.Customer_Master_Id = cust.Customer_Master_Id INNER JOIN
                dbo.TmX_Customer_Detail AS custDtl ON custDtl.Customer_Master_Id = cust.Customer_Master_Id INNER JOIN
                dbo.TmX_Person AS person ON person.Person_ID = custDtl.Person_ID INNER JOIN
                dbo.TmX_Lookup AS lkp ON lkp.Lookup_ID = loan.Application_Status_Lkp INNER JOIN
                dbo.TmX_Company_Branch AS branch ON branch.Company_Branch_Id = loan.Company_Branch_Id LEFT OUTER JOIN
                dbo.WorkflowInbox AS wfInbox ON loan.Process_Instance_Id = wfInbox.ProcessId) AS loanApplication
                GROUP BY Process_Instance_ID, Loan_Application_ID, Company_Branch_Id, Loan_Application_Number, Application_Status_Lkp, Creator_Id, Creator,Creator_Name, Creator_Location_ID, Customer_Master_Id, National_Identifier_Value, 
                                            Status, Customer_Name, Full_Name, Product_Name, Loan_Product_Id, Loan_Application_Date, Branch_Code, User_Id, Product_Description, Total_Tenure, Branch_Name, Approved_Loan_Amount, 
                                            Total_Recieiveable_Amount, Created_Date, Last_Updated_Date, Total_Installments, Installment_Amount)
SELECT        appCTE.Process_Instance_ID, appCTE.Loan_Application_ID, appCTE.Company_Branch_Id, appCTE.Loan_Application_Number, appCTE.Application_Status_Lkp, appCTE.Creator_Id, appCTE.Creator,appCTE.Creator_Name, 
        appCTE.Creator_Location_ID, appCTE.Customer_Master_Id, appCTE.National_Identifier_Value, appCTE.Status, appCTE.Customer_Name, appCTE.Full_Name, appCTE.Product_Name, appCTE.Loan_Product_Id, 
        appCTE.Loan_Application_Date, appCTE.Branch_Code, appCTE.User_Id, appCTE.Product_Description, appCTE.Total_Tenure, appCTE.Branch_Name, appCTE.Approved_Loan_Amount, appCTE.Total_Recieiveable_Amount, 
        wfInstance.StateName AS Current_State, inboxUser.User_ID AS Inbox_User_ID, (CASE WHEN Total_Rows > 1 THEN 'Multiple Users' ELSE inboxUser.User_Name END) AS Inbox_User,(CASE WHEN Total_Rows > 1 THEN 'Multiple Users' ELSE inboxUser.First_Name +' '+inboxUser.Last_Name END) AS Inbox_Name, map.Role_Id AS Inbox_User_Role_ID, 
        appCTE.Created_Date, appCTE.Last_Updated_Date, appCTE.Total_Installments, appCTE.Installment_Amount,wfHistory.transTime AS 'Transition_Time'
FROM            appCTE LEFT OUTER JOIN
        dbo.WorkflowProcessInstance AS wfInstance ON wfInstance.Id = appCTE.Process_Instance_ID LEFT OUTER JOIN
        dbo.WorkflowInbox AS wfInbox ON wfInbox.ProcessId = appCTE.Process_Instance_ID AND NOT EXISTS
            (SELECT        1 AS Expr1
            FROM            dbo.WorkflowInbox AS wfInboxTemp
            WHERE        (ProcessId = appCTE.Process_Instance_ID) AND (Id > wfInbox.Id)) LEFT OUTER JOIN
        dbo.TmX_User AS inboxUser ON inboxUser.User_ID = wfInbox.IdentityId LEFT OUTER JOIN
        dbo.TmX_User_Role_Mapping AS map ON map.User_Id = inboxUser.User_ID
        LEFT JOIN (SELECT max(wfhist.TransitionTime) AS transTime,wfhist.ProcessId FROM dbo.WorkflowProcessTransitionHistory wfhist Where wfhist.TriggerName not in ('SetState') GROUP BY wfhist.ProcessId) wfHistory ON wfHistory.ProcessId = appCTE.Process_Instance_Id
GO
/* === dbo.Tmx_Loan_Limit_VW (VIEW) === */
CREATE View dbo.Tmx_Loan_Limit_VW
AS
Select 
txLimit.Loan_Limit_ID as Loan_Limit_Id,
txLimit.User_ID as User_Id,
txu.User_Name as User_Name,
txLimit.Amount_From as Amount_From,
txLimit.Amount_To as Amount_To,
tcb.Branch_Name as Branch_Name,
txp.Product_Name as Product_Name,
txl.Visible_Value as User_Type,
txr.Role_Name as Role_Name,
txLoc.Location_Name as Location_Name,
txLimit.Company_Branch_ID as Branch_Id,
txLimit.Product_Id as Product_Id,
txLimit.User_Type_Lkp as User_Type_Lkp,
txLimit.Role_ID as Role_Id,
txLimit.Location_ID as Location_Id,
txLimit.Last_Updated_Date as Last_Updated_Date
from dbo.TmX_Loan_Limit txLimit
inner join dbo.tmx_user txu on txLimit.User_ID = txu.User_ID
left join dbo.TmX_Company_Branch tcb on txLimit.Company_Branch_ID = tcb.Company_Branch_Id
left join dbo.TmX_Product txp on txLimit.Product_Id = txp.Product_ID
left join dbo.TmX_Lookup txl on txl.Lookup_ID = txLimit.User_Type_Lkp
left join dbo.tmx_role txr on txr.Role_ID = txLimit.Role_ID
left join dbo.Tmx_Location txLoc on txLoc.Location_ID = txLimit.Location_ID
GO
/* === dbo.TmX_Loan_Product_VW (VIEW) === */

CREATE VIEW [TmX_Loan_Product_VW]([Tenant_ID],[Loan_Product_ID],[Product_Code],[Product_Name],[Product_Description],[Product_Type_Lkp],[Product_Tenure_Months],[Created_By],[Created_Date],[Last_Updated_By],[Last_Updated_Date],[Repayment_Mode_Lkp],[Repayment_Frequency_Lkp],[Documentation_Fee],[Service_Fee],[Processing_Fee],[Currency_ID],[Effective_Start_Date],[Effective_End_Date],[Is_Group],[Is_Individual],[Status])
AS
SELECT [TmX_Loan_Product].[Tenant_ID],[TmX_Loan_Product].[Loan_Product_ID],[TmX_Loan_Product].[Product_Code],[TmX_Loan_Product].[Product_Name],[TmX_Loan_Product].[Product_Description],[TmX_Loan_Product].[Product_Type_Lkp],[TmX_Loan_Product].[Product_Tenure_Months],[TmX_Loan_Product].[Created_By],[TmX_Loan_Product].[Created_Date],[TmX_Loan_Product].[Last_Updated_By],[TmX_Loan_Product].[Last_Updated_Date],[TmX_Loan_Product].[Repayment_Mode_Lkp],[TmX_Loan_Product].[Repayment_Frequency_Lkp],[TmX_Loan_Product].[Documentation_Fee],[TmX_Loan_Product].[Service_Fee],[TmX_Loan_Product].[Processing_Fee],[TmX_Loan_Product].[Currency_ID],[TmX_Loan_Product].[Effective_Start_Date],[TmX_Loan_Product].[Effective_End_Date],[TmX_Loan_Product].[Is_Group],[TmX_Loan_Product].[Is_Individual],(CASE WHEN dbo.TmX_Loan_Product.Effective_Start_Date <=     GetUTCDate( ) AND dbo.TmX_Loan_Product.Effective_End_Date >=     GetUTCDate( ) THEN 'Active' ELSE 'Inactive' END)
	FROM [TmX_Loan_Product]

GO
/* === dbo.TmX_Loan_Treasury_VW (VIEW) === */
CREATE VIEW TmX_Loan_Treasury_VW
--WITH SCHEMABINDING
AS
SELECT 
app.Company_Branch_Id,
app.Loan_Product_Id,
app.Loan_Application_ID,
app.Client_Reference_Number,
app.Loan_Application_Date,
app.Requested_Loan_Amount,
app.Approved_Loan_Amount,
app.Total_Recieiveable_Amount,
app.Loan_Disbursement_Date,
app.Loan_Maturity_Date,
app.Total_Installments,
app.Installment_Amount,
app.User_Id,
app.Currency_Id,
app.Insurance_Premium_Amount,
app.Asset_Insurance_Premium_Amount,
app.Application_Status_Lkp,
app.Created_By,app.Created_Date,
app.Loan_Application_Number,
app.Total_Tenure,
app.Other_Loan_Institute_Name,
app.Other_Loan_Total_Amount,
app.Other_Loan_Usage,
app.Service_Charges,
app.Documentation_Fee,
app.Process_Instance_Id,
app.Loan_Cycle,
app.Channel_Reference_Id,
app.Geofence_Id,
app.Status,
app.Error,
app.Accumulative_Poverty_Score,
app.Accumulated_Credit_Score,
app.Type_Of_Screening_Lkp,
app.Loan_Type,
app.Utilization_Comments,
app.App_Version_Number,
app.Other_Loan_Outstanding_Amount,
app.Total_Loan_Utilization,
app.Previous_Loan_Amount,
app.Other_Loan_Completion_Date,
app.Previous_Psc_Score,
app.Training_Fee,
app.Loan_Purpose,
app.Is_Nominee_Available,
app.MW_Posted_Date,
app.Multiple_Loan_Indicator_Lkp,
app.Loan_Utilization_Check_Lkp,
app.Takaful_Amount,
app.Mobile_ID,
app.Is_Attached,
cust.Customer_Name,
bra.Branch_Name,
usr.User_Name AS 'Inbox_User_Name', 
usr.User_ID AS 'Inbox_User_ID',
product.Product_Name
FROM dbo.TmX_Loan_Application AS app
JOIN dbo.TmX_Customer_Master cust ON cust.Loan_Application_Id = app.Loan_Application_ID
JOIN dbo.TmX_Company_Branch bra ON bra.Company_Branch_Id = app.Company_Branch_Id
JOIN dbo.WorkflowInbox inbox ON inbox.ProcessId = app.Process_Instance_Id
JOIN dbo.TmX_User usr ON usr.User_ID = inbox.IdentityId
JOIN dbo.TmX_Product product ON product.Product_Id = app.Loan_Product_Id

GO
/* === dbo.TmX_Organization_VW (VIEW) === */
CREATE VIEW dbo.TmX_Organization_VW
AS
SELECT DISTINCT 
                         dbo.TmX_Organization.Organization_ID, dbo.TmX_Organization.Last_Updated_Date, dbo.TmX_Organization.Organization_Code, dbo.TmX_Organization.Organization_Identification_Number, 
                         dbo.TmX_Organization.Organization_Name, dbo.TmX_Organization.Active_Flag, COUNT(dbo.TmX_Customer_Organization_Relation_Mapping.Customer_Master_Id) AS Persons
FROM            dbo.TmX_Organization LEFT OUTER JOIN
                         dbo.TmX_Customer_Organization_Relation_Mapping ON dbo.TmX_Organization.Organization_ID = TmX_Customer_Organization_Relation_Mapping.Organization_Id
GROUP BY dbo.TmX_Organization.Organization_ID, dbo.TmX_Organization.Last_Updated_Date, dbo.TmX_Organization.Organization_Code, dbo.TmX_Organization.Organization_Identification_Number, 
                         dbo.TmX_Organization.Organization_Name,dbo.TmX_Organization.Active_Flag
GO
/* === dbo.TmX_PJP_Master_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_PJP_Master_VW]
AS
SELECT   ISNULL(CAST((row_number() OVER (ORDER BY T1.PJP_Master_Id)) AS int), 0) AS EDMXID, T1.PJP_Master_Id, T1.PJP_Name, T1.PJP_Description, T1.Effective_Start_Date, T1.Effective_End_Date, T1.PJP_Frequency_Lkp_ID, 
T1.PJP_Type_Lkp_ID, T1.Tenant_Id, T1.Location_Id, U1.User_Name AS PJP_Cluster_User, COUNT(T3.Customer_PJP_Id) AS Customer_PJP_Count, COUNT(T4.Geofence_PJP_Id) AS Geofence_PJP_Count, 
(CASE WHEN CONVERT(VARCHAR(10), T1.effective_start_date, 111) <= CONVERT(VARCHAR(10), getdate(), 111) AND CONVERT(VARCHAR(10), T1.effective_end_date, 111) >= CONVERT(VARCHAR(10), getdate(), 111) THEN 'Active' WHEN CONVERT(VARCHAR(10), T1.effective_start_date, 111) >CONVERT(VARCHAR(10), getdate(), 111) THEN 'Pending' ELSE 'Inactive' END) AS Status
FROM            TmX_PJP_Master T1 LEFT OUTER JOIN
                         TmX_PJP_Cluster T2 ON T1.PJP_Master_Id = T2.PJP_Master_Id LEFT OUTER JOIN
                         TmX_User U1 ON T2.User_Id = U1.User_Id LEFT OUTER JOIN
                         TmX_Customer_PJP T3 ON T1.PJP_Master_Id = T3.PJP_Master_Id AND T3.Effective_End_Date >= GETUTCDATE() LEFT OUTER JOIN
                         TmX_Geofence_PJP T4 ON T1.PJP_Master_Id = T4.PJP_Master_Id AND T4.Effective_End_Date >= GETUTCDATE()
GROUP BY T1.PJP_Master_Id, T1.PJP_Name, T1.PJP_Description, T1.Effective_Start_Date, T1.Effective_End_Date, T1.PJP_Frequency_Lkp_ID, T1.PJP_Type_Lkp_ID, T1.Tenant_Id, T1.Location_Id, U1.User_Name

GO
/* === dbo.TmX_Product_Rate_Detail_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Product_Rate_Detail_VW] AS  
SELECT  top 1 * from TmX_Product_Rate_Detail order by Product_Rate_Detail_Id desc

GO
/* === dbo.TmX_Product_Rule_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_Product_Rule_VW]
AS
SELECT     productRule.Product_Rule_Id,product.Product_Id,Product.Product_Name,productRule.Rule_Name,productRule.Rule_Error_Message,productRule.Workflow_State,productRule.Rule_XML,  
           (CASE WHEN productRule.Is_Active=1 THEN 'Active' ELSE 'InActive' END) AS Status,
		   productRule.Created_By,productRule.Created_Date,productRule.Last_Updated_By,productRule.Last_Updated_Date 
FROM            dbo.TmX_Product_Rule productRule 
JOIN TmX_Product product ON product.product_id = productRule.Product_ID

GO
/* === dbo.TmX_Product_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Product_VW]  
AS  
SELECT        txp.Tenant_ID, txp.Product_ID, txp.Product_Code, txp.Product_Name, txp.Product_Description, txp.Product_Type_Lkp, txl.Visible_Value AS Product_Type,
				txp.Product_Tenure_Months, txp.Created_By, txp.Created_Date, txp.Last_Updated_By, txp.Last_Updated_Date, txp.Repayment_Mode_Lkp,   
                         txp.Repayment_Frequency_Lkp, txp.Documentation_Fee, txp.Service_Fee, 
						 txp.Processing_Fee, txp.Currency_ID, txp.Effective_Start_Date, txp.Effective_End_Date,
						  txp.Group_Flag, txp.Individual_Flag,   
                         (CASE WHEN txp.Effective_Start_Date <= GETUTCDATE() AND txp.Effective_End_Date >= GETUTCDATE() THEN 'Active' ELSE 'Inactive' END) AS Status  
FROM            dbo.TmX_Product txp
INNER JOIN dbo.TmX_Lookup txl ON txp.Product_Type_Lkp = txl.Lookup_ID

GO
/* === dbo.TmX_Request_List_VW (VIEW) === */




CREATE VIEW [dbo].[TmX_Request_List_VW]
AS
SELECT 
txr.Request_Id, 
txr.Request_Type_Code,
txr.Entity_Status_Code,
txr.Request_Status_Code,
txr.Created_By, 
txr.Created_Date, 
txre.Created_Date AS Executed_Date, 
txre.Created_By as Executed_By,
txscEn.Status_Dsc AS Entity_Status,
txscReq.Status_Dsc AS Request_Status,
txrt.Request_Type_Dsc AS Request_Type
FROM dbo.TmX_Request txr
LEFT JOIN dbo.TmX_Status_Code txscEn ON txr.Entity_Status_Code = txscEn.Status_Code
LEFT JOIN dbo.TmX_Status_Code txscReq ON txr.Request_Status_Code = txscReq.Status_Code
LEFT JOIN dbo.TmX_Request_Type txrt ON txr.Request_Type_Code = txrt.Request_Type_Code
LEFT JOIN dbo.TmX_Request_Execution txre ON txr.Request_Id = txre.Request_Id AND txr.Request_Status_Code = txre.To_Status
LEFT JOIN dbo.TmX_User txue ON txre.Created_By = txue.User_ID

GO
/* === dbo.TmX_Role_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Role_VW] AS  SELECT  COUNT( User_Role_Mapping.User_Id)  AS User_Count, dbo.TmX_Role.Role_Id, dbo.TmX_Role.Role_Name, dbo.TmX_Role.Effective_Start_Date, dbo.TmX_Role.Effective_End_Date, dbo.TmX_Role.Created_By, dbo.TmX_Role.Created_Date, dbo.TmX_Role.Last_Updated_By, dbo.TmX_Role.Last_Updated_Date, dbo.TmX_Role.Tenant_Id, dbo.TmX_Role.Role_Description, (CASE WHEN dbo.TmX_Role.Effective_Start_Date <=  GetUTCDate( ) AND dbo.TmX_Role.Effective_End_Date >=  GetUTCDate( ) THEN 'Active' WHEN dbo.TmX_Role.Effective_Start_Date >=  GetUTCDate( ) THEN 'Pending' ELSE 'Inactive' END) AS Status FROM dbo.TmX_Role   LEFT OUTER JOIN   dbo.TmX_User_Role_Mapping AS User_Role_Mapping ON dbo.TmX_Role.Role_Id = User_Role_Mapping.Role_Id GROUP BY User_Role_Mapping.Role_Id, dbo.TmX_Role.Role_Id, dbo.TmX_Role.Role_Name, dbo.TmX_Role.Effective_Start_Date, dbo.TmX_Role.Effective_End_Date, dbo.TmX_Role.Created_By, dbo.TmX_Role.Created_Date, dbo.TmX_Role.Last_Updated_By, dbo.TmX_Role.Last_Updated_Date, dbo.TmX_Role.Tenant_Id, dbo.TmX_Role.Role_Description

GO
/* === dbo.TmX_Transaction_VW (VIEW) === */

CREATE VIEW [dbo].[TmX_Transaction_VW]
AS
WITH appCTE AS (
SELECT
	trans.Transaction_ID,
	trans.Tenant_Id,
	trans.Company_Branch_Id,
	trans.Process_Instance_Id,
	trans.Client_Reference_Number,
	trans.Created_By,
	trans.Created_Date,
	trans.Last_Updated_By,
	trans.Last_Updated_Date,
	trans.Is_Workflow_Attached,
	trans.Transaction_Type_Lkp,
	trans.Transaction_Date,
	transLkp.Visible_Value AS Transaction_Type,
	trans.Transaction_Number,
	trans.Transaction_Status_Lkp,
	cust.Customer_Code,
	cust.National_Identifier_Value,
	cust.Customer_Name,
	trans.Product_Id,
	prod.Product_Name,
	branch.Branch_Name,
	usr.User_Name AS Creator,
	usr.First_Name + ' ' + usr.Last_Name AS Creator_Name,
	wfInstnace.StateName AS Current_State,
	--inboxUsr.User_ID AS Inbox_User_ID,
	usr.User_Id as Creator_Id,
	ISNULL(usr.Location_ID,
	branch.Location_ID) AS Creator_Location_Id,
	--inboxUsr.User_Name AS Inbox_User,
	--inboxUsr.First_Name + ' ' + inboxUsr.Last_Name AS Inbox_Name,
	lkp.Visible_Value AS Status,
	COUNT(*) AS Total_Rows
	--wfInbox.IdentityId 
FROM
	dbo.TmX_Transaction AS trans
INNER JOIN dbo.TmX_Customer_Master AS cust ON
	cust.Transaction_Id = trans.Transaction_Id
INNER JOIN dbo.TmX_Product AS prod ON
	prod.Product_ID = trans.Product_Id
LEFT OUTER JOIN dbo.TmX_Company_Branch AS branch ON
	branch.Company_Branch_Id = trans.Company_Branch_Id
LEFT OUTER JOIN dbo.TmX_User AS usr ON
	usr.User_ID = trans.User_Id
LEFT OUTER JOIN dbo.WorkflowProcessInstance AS wfInstnace ON
	trans.Process_Instance_Id = wfInstnace.RootProcessId
LEFT OUTER JOIN dbo.WorkflowInbox AS wfInbox ON
	trans.Process_Instance_Id = wfInbox.ProcessId
INNER JOIN dbo.TmX_Lookup AS lkp ON
	lkp.Lookup_ID = trans.Transaction_Status_Lkp
INNER JOIN dbo.TmX_Lookup AS transLkp ON
	transLkp.Lookup_ID = trans.Transaction_Type_Lkp
GROUP BY
	trans.Transaction_ID,
	trans.Tenant_Id,
	trans.Company_Branch_Id,
	trans.Process_Instance_Id,
	trans.Client_Reference_Number,
	trans.Created_By,
	trans.Created_Date,
	trans.Last_Updated_By,
	trans.Last_Updated_Date,
	trans.Is_Workflow_Attached,
	trans.Transaction_Type_Lkp,
	trans.Transaction_Date,
	transLkp.Visible_Value,
	trans.Transaction_Number,
	trans.Transaction_Status_Lkp,
	cust.Customer_Code,
	cust.National_Identifier_Value,
	cust.Customer_Name,
	trans.Product_Id,
	prod.Product_Name,
	branch.Branch_Name,
	usr.User_Name,
	usr.First_Name,
	usr.Last_Name,
	wfInstnace.StateName,
	usr.User_Id,
	usr.Location_ID,
	branch.Location_ID,
	--wfInbox.IdentityId,
	lkp.Visible_Value)
SELECT
	appCTE.Transaction_ID,
	appCTE.Tenant_Id,
	appCTE.Company_Branch_Id,
	appCTE.Process_Instance_Id,
	appCTE.Client_Reference_Number,
	appCTE.Created_By,
	appCTE.Created_Date,
	appCTE.Last_Updated_By,
	appCTE.Last_Updated_Date,
	appCTE.Is_Workflow_Attached,
	appCTE.Transaction_Type_Lkp,
	appCTE.Transaction_Date,
	appCTE.Transaction_Type,
	appCTE.Transaction_Number,
	appCTE.Transaction_Status_Lkp,
	appCTE.Customer_Code,
	appCTE.National_Identifier_Value,
	appCTE.Customer_Name,
	appCTE.Product_Id,
	appCTE.Product_Name,
	appCTE.Branch_Name,
	appCTE.Creator,
	appCTE.Creator_Name,
	appCTE.Current_State,
	(CASE WHEN (appCTE.Total_Rows > 1) THEN NULL ELSE inboxUser.User_ID END) AS Inbox_User_ID,   --inboxUsr.User_ID AS Inbox_User_ID,
	appCTE.Creator_Id,
	appCTE.Creator_Location_Id,
	(CASE WHEN (appCTE.Total_Rows > 1) THEN NULL ELSE inboxUser.User_Name END) AS Inbox_User, --inboxUsr.User_Name AS Inbox_User,
	(CASE WHEN (appCTE.Total_Rows > 1) THEN 'Multiple Users' ELSE inboxUser.First_Name + ' ' + inboxUser.Last_Name END) AS Inbox_Name, --inboxUsr.First_Name + ' ' + inboxUsr.Last_Name AS Inbox_Name,
	appCTE.Status
	--appCTE.Total_Rows
FROM appCTE
LEFT OUTER JOIN
                              dbo.WorkflowProcessInstance AS wfInstance ON wfInstance.Id = appCTE.Process_Instance_ID LEFT OUTER JOIN
                              dbo.WorkflowInbox AS wfInbox ON wfInbox.ProcessId = appCTE.Process_Instance_ID AND NOT EXISTS
                                  (SELECT        1 AS Expr1
                                    FROM            dbo.WorkflowInbox AS wfInboxTemp
                                    WHERE        (ProcessId = appCTE.Process_Instance_ID) AND (Id > wfInbox.Id)) LEFT OUTER JOIN
                              dbo.TmX_User AS inboxUser ON TRY_CONVERT(uniqueidentifier, inboxUser.User_ID) = wfInbox.IdentityId LEFT OUTER JOIN
                              dbo.TmX_User_Role_Mapping AS map ON map.User_Id = inboxUser.User_ID
GO
/* === dbo.TmX_User_Information_VW (VIEW) === */

CREATE view [dbo].[TmX_User_Information_VW] 
as 
SELECT        COUNT(cbum.Company_Branch_Id) AS BranchCount,
  STRING_AGG ( ISNULL(bra.Branch_Name,'N/A'), ', ') as Branch_Name, ' '+STRING_AGG ( ISNULL(bra.Company_Branch_Id,0), ', ')+', '  as Company_Branch_Id,
  --null as Company_Branch_Id,
 dbo.TmX_User.User_Id, dbo.TmX_User.User_Name,
 dbo.TmX_User.Created_Date, 
 dbo.TmX_User.Contact_Number as Phone_Number_1, 
 device.Phone_Number_2, 
 dbo.TmX_User.User_Type_Lkp_ID,
 dbo.TmX_User.Effective_Start_Date, dbo.TmX_User.Effective_End_Date,
 TmX_User_1.Parent_User_Id, TmX_User_1.User_Name AS supervisor, 
 dbo.TmX_Device.Device_Id, dbo.TmX_User.First_Name, dbo.TmX_User.Middle_Name, dbo.TmX_User.Last_Name, dbo.TmX_User.Location_ID,
 (CASE WHEN dbo.TmX_User.Effective_Start_Date <= GETUTCDATE() AND 
 dbo.TmX_User.Effective_End_Date >= GETUTCDATE() THEN 'Active' WHEN dbo.TmX_User.Effective_Start_Date >= GETUTCDATE() THEN 'Pending' ELSE 'Inactive' END) AS Status, dbo.TmX_User.Email_Address,
       TmX_Role.Role_Name,TmX_Role.Role_ID
FROM            dbo.TmX_User LEFT OUTER JOIN
                         dbo.TmX_User AS TmX_User_1 ON dbo.TmX_User.Parent_User_Id = TmX_User_1.User_Id LEFT OUTER JOIN
                         dbo.TmX_User_Device INNER JOIN
                         dbo.TmX_Device ON dbo.TmX_User_Device.Device_Id = dbo.TmX_Device.Device_Id AND dbo.TmX_User_Device.Effective_Start_Date < GETUTCDATE() AND dbo.TmX_User_Device.Effective_End_Date > GETUTCDATE() ON 
                         dbo.TmX_User.User_Id = dbo.TmX_User_Device.User_Id 
       LEFT OUTER JOIN
                         dbo.TmX_Company_Branch_Users_Mapping AS cbum ON dbo.TmX_User.User_Id = cbum.User_Id AND cbum.Effective_Start_Date < GETUTCDATE() AND cbum.Effective_End_Date > GETUTCDATE()
       LEFT OUTER JOIN TmX_Company_Branch bra on bra.Company_Branch_Id = cbum.Company_Branch_Id
	   LEFT JOIN TmX_User_Role_Mapping urm on TmX_User.User_Id = urm.User_Id
       LEFT JOIN TmX_Role on urm.Role_Id = TmX_Role.Role_Id
       LEFT JOIN Tmx_Device_Detail device on device.Device_Id = dbo.TmX_User_Device.Device_Id
	    
GROUP BY dbo.TmX_User.User_Id, dbo.TmX_User.User_Name, dbo.TmX_User.Contact_Number, device.Phone_Number_2, dbo.TmX_User.User_Type_Lkp_ID, dbo.TmX_User.Effective_Start_Date, 
                         dbo.TmX_User.Effective_End_Date, TmX_User_1.Parent_User_Id, TmX_User_1.User_Name, dbo.TmX_Device.Device_Id, dbo.TmX_User.First_Name, dbo.TmX_User.Middle_Name, dbo.TmX_User.Last_Name, dbo.TmX_User.Location_ID,
                         dbo.TmX_User.Created_Date, 
       dbo.TmX_User.Email_Address,TmX_Role.Role_Name,TmX_Role.Role_ID

GO
/* === dbo.TmX_Workflow_Application_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Workflow_Application_VW] 
AS
SELECT ISNULL(ROW_NUMBER() OVER(ORDER BY (SELECT 1)),0) AS RowNumber, 
Application_ID,User_Id,Company_Branch_Id,Product_Id,Requested_Amount,Process_Instance_ID,
Application_Type, Application_Status_Lkp,Application_Number,Application_Date,Creator,Is_Attached,
Creator_Location_Id, Current_State, Customer_UDF,Branch_Phone_Number,Status
 FROM
(
SELECT 
	txla.Loan_Application_ID AS Application_ID,txla.User_Id,txcb.Company_Branch_Id,Loan_Product_Id AS 'Product_Id',
	Requested_Loan_Amount AS Requested_Amount,Process_Instance_ID,Application_Status_Lkp,
	'LoanApplication' AS Application_Type, Loan_Application_Number as 'Application_Number',
	Loan_Application_Date as 'Application_Date',txla.Created_By AS Creator, txla.Is_Attached,
	ISNULL(txu.Location_Id, txcb.Location_Id) as Creator_Location_Id,wfInstnace.StateName AS Current_State,
	tcm.UDF_Data as 'Customer_UDF',txcb.Branch_Phone_Number_1 as Branch_Phone_Number,txl.Visible_Value as Status
	FROM TmX_Loan_Application txla
	Inner join Tmx_Customer_Master tcm on txla.Loan_Application_Id = tcm.Loan_Application_Id
	INNER JOIN Tmx_User txu on txla.User_Id = txu.User_Id
	Inner Join Tmx_Company_Branch txcb on txcb.Company_Branch_Id = txla.Company_Branch_Id
	LEFT JOIN WorkflowProcessInstance AS wfInstnace ON  txla.Process_Instance_Id = wfInstnace.RootProcessId 
	Left join Tmx_Lookup txl on txla.Application_Status_Lkp = txl.Lookup_Id
UNION
SELECT  
	txa.Account_Application_ID AS Application_ID,txa.User_Id,txcb.Company_Branch_Id,Product_Id,
	Initial_Deposit_Amount AS Requested_Amount,Process_Instance_ID,Application_Status_Lkp,
	'AccountApplication' AS Application_Type, Account_Application_Number as 'Application_Number',
	Account_Opening_Request_Date as 'Application_Date',
	txa.Created_By AS Creator, txa.Is_Attached,
	ISNULL(txu.Location_Id, txcb.Location_Id) as Creator_Location_Id,wfInstnace.StateName AS Current_State,
	tcm.UDF_Data as 'Customer_UDF',txcb.Branch_Phone_Number_1 as Branch_Phone_Number,txl.Visible_Value as Status
	FROM Tmx_Account_Application txa
	Inner join Tmx_Customer_Master tcm on txa.Account_Application_Id = tcm.Account_Application_Id
	INNER JOIN Tmx_User txu on txa.User_Id = txu.User_Id
	Inner Join Tmx_Company_Branch txcb on txcb.Company_Branch_Id = txa.Company_Branch_Id
	LEFT JOIN WorkflowProcessInstance AS wfInstnace ON  txa.Process_Instance_Id = wfInstnace.RootProcessId 
	Left join Tmx_Lookup txl on txa.Application_Status_Lkp = txl.Lookup_Id
UNION
	SELECT Transaction_Id AS Application_ID, txn.User_Id , txcb.Company_Branch_Id, Product_Id,
	Product_Id AS Requested_Amount , Process_Instance_Id,Transaction_Status_Lkp as 'Application_Status_Lkp',
	'TradeRepository' AS Application_Type,Transaction_Number as 'Application_Number',
	Transaction_Date as 'Application_Date',
	txn.Created_By AS Creator, txn.Is_Workflow_Attached as 'Is_Attached',
	ISNULL(txu.Location_Id, txcb.Location_Id) as Creator_Location_Id,wfInstnace.StateName AS Current_State,
	'' as 'Customer_UDF',txcb.Branch_Phone_Number_1 as Branch_Phone_Number,txl.Visible_Value as Status
	FROM dbo.TmX_Transaction txn
	INNER JOIN Tmx_User txu on txn.User_Id = txu.User_Id
	Inner Join Tmx_Company_Branch txcb on txcb.Company_Branch_Id = txn.Company_Branch_Id
	LEFT JOIN WorkflowProcessInstance AS wfInstnace ON  txn.Process_Instance_Id = wfInstnace.RootProcessId 
	Left join Tmx_Lookup txl on txn.Transaction_Status_Lkp = txl.Lookup_Id
) As WorkflowApp
GO
/* === dbo.TmX_Workflow_Application_VW2 (VIEW) === */
CREATE   VIEW [dbo].[TmX_Workflow_Application_VW2]
AS
SELECT
  CAST(0 AS BIGINT)                          AS RowNumber,
  txn.Transaction_Id                         AS Application_ID,
  txn.User_Id,
  txcb.Company_Branch_Id,
  txn.Product_Id,
  txn.Product_Id                             AS Requested_Amount,
  txn.Process_Instance_ID,
  txn.Transaction_Status_Lkp                 AS Application_Status_Lkp,
  'TradeRepository'                          AS Application_Type,
  txn.Transaction_Number                     AS Application_Number,
  txn.Transaction_Date                       AS Application_Date,
  txn.Created_By                             AS Creator,
  txn.Is_Workflow_Attached                   AS Is_Attached,
  ISNULL(txu.Location_Id, txcb.Location_Id)  AS Creator_Location_Id,
  wfInstance.StateName                       AS Current_State,
  ''                                         AS Customer_UDF,
  txcb.Branch_Phone_Number_1                 AS Branch_Phone_Number,
  txl.Visible_Value                          AS Status
FROM   dbo.TmX_Transaction        txn
INNER  JOIN Tmx_User              txu         ON txn.User_Id                = txu.User_Id
INNER  JOIN Tmx_Company_Branch    txcb        ON txcb.Company_Branch_Id     = txn.Company_Branch_Id
LEFT   JOIN WorkflowProcessInstance wfInstance ON txn.Process_Instance_Id   = wfInstance.RootProcessId
LEFT   JOIN Tmx_Lookup            txl         ON txn.Transaction_Status_Lkp = txl.Lookup_Id;
GO
/* === dbo.TmX_Workflow_History_VW (VIEW) === */
CREATE VIEW TmX_Workflow_History_VW as
SELECT        history.ProcessId AS Process_Instance_Id, usr.User_Name AS Actor, history.FromActivityName AS From_Activity, history.ToActivityName AS To_Activity, history.TransitionTime AS Transition_Time, 
                         history.TransitionClassifier AS Transition, history.TriggerName
FROM            dbo.TmX_User AS usr INNER JOIN
                         dbo.WorkflowProcessTransitionHistory AS history ON usr.User_ID = history.ActorIdentityId

GO
/* === dbo.TmX_Workflow_VW (VIEW) === */
CREATE VIEW [dbo].[TmX_Workflow_VW] 
AS  
SELECT product.Product_Id,product.Product_Code,product.Product_Name,product.Workflow_Scheme_Code,product.Created_By,product.Created_Date,product.Last_Updated_By,product.Last_Updated_Date,product.Effective_Start_Date,product.Effective_End_Date 
FROM TmX_Product product
JOIN WorkflowScheme workflow ON workflow.Code = product.Workflow_Scheme_Code
Where product.Effective_Start_Date <= GETDATE() AND product.Effective_End_Date > GETDATE()

GO
/* === dbo.tU_TmX_Loan_Product_Checklist (SQL_TRIGGER) === */


CREATE TRIGGER tU_TmX_Loan_Product_Checklist ON TmX_Loan_Product_Checklist FOR UPDATE AS
/* ERwin Builtin Trigger */
/* UPDATE trigger on TmX_Loan_Product_Checklist */
BEGIN
  DECLARE  @numrows int,
           @nullcnt int,
           @validcnt int,
           @insLoan_Product_Checklist_ID integer,
           @errno   int,
           @severity int,
           @state    int,
           @errmsg  varchar(255)

  SELECT @numrows = @@rowcount
  /* ERwin Builtin Trigger */
  /* TmX_Tenant  TmX_Loan_Product_Checklist on child update no action */
  /* ERWIN_RELATION:CHECKSUM="000349d2", PARENT_OWNER="", PARENT_TABLE="TmX_Tenant"
    CHILD_OWNER="", CHILD_TABLE="TmX_Loan_Product_Checklist"
    P2C_VERB_PHRASE="", C2P_VERB_PHRASE="", 
    FK_CONSTRAINT="R_428", FK_COLUMNS="Tenant_ID" */
  IF
    /* %ChildFK(" OR",UPDATE) */
    UPDATE(Tenant_ID)
  BEGIN
    SELECT @nullcnt = 0
    SELECT @validcnt = count(*)
      FROM inserted,TmX_Tenant
        WHERE
          /* %JoinFKPK(inserted,TmX_Tenant) */
          inserted.Tenant_ID = TmX_Tenant.Tenant_ID
    /* %NotnullFK(inserted," IS NULL","select @nullcnt = count(*) from inserted where"," AND") */
    select @nullcnt = count(*) from inserted where
      inserted.Tenant_ID IS NULL
    IF @validcnt + @nullcnt != @numrows
    BEGIN
      SELECT @errno  = 30007,
             @errmsg = 'Cannot update TmX_Loan_Product_Checklist because TmX_Tenant does not exist.'
      GOTO error
    END
  END

  /* ERwin Builtin Trigger */
  /* TmX_Loan_Product  TmX_Loan_Product_Checklist on child update no action */
  /* ERWIN_RELATION:CHECKSUM="00000000", PARENT_OWNER="", PARENT_TABLE="TmX_Loan_Product"
    CHILD_OWNER="", CHILD_TABLE="TmX_Loan_Product_Checklist"
    P2C_VERB_PHRASE="", C2P_VERB_PHRASE="", 
    FK_CONSTRAINT="R_427", FK_COLUMNS="Loan_Product_ID" */
  IF
    /* %ChildFK(" OR",UPDATE) */
    UPDATE(Loan_Product_ID)
  BEGIN
    SELECT @nullcnt = 0
    SELECT @validcnt = count(*)
      FROM inserted,TmX_Loan_Product
        WHERE
          /* %JoinFKPK(inserted,TmX_Loan_Product) */
          inserted.Loan_Product_ID = TmX_Loan_Product.Loan_Product_ID
    /* %NotnullFK(inserted," IS NULL","select @nullcnt = count(*) from inserted where"," AND") */
    select @nullcnt = count(*) from inserted where
      inserted.Loan_Product_ID IS NULL
    IF @validcnt + @nullcnt != @numrows
    BEGIN
      SELECT @errno  = 30007,
             @errmsg = 'Cannot update TmX_Loan_Product_Checklist because TmX_Loan_Product does not exist.'
      GOTO error
    END
  END


  /* ERwin Builtin Trigger */
  RETURN
error:
   RAISERROR (@errmsg, -- Message text.
              @severity, -- Severity (0~25).
              @state) -- State (0~255).
    rollback transaction
END

GO
/* === workflow.spWorkflowProcessResetRunningStatus (SQL_STORED_PROCEDURE) === */

CREATE PROCEDURE [spWorkflowProcessResetRunningStatus]   
   
 AS BEGIN
		UPDATE [WorkflowProcessInstanceStatus] SET [WorkflowProcessInstanceStatus].[Status] = 2 WHERE [WorkflowProcessInstanceStatus].[Status] = 1
	END

GO
